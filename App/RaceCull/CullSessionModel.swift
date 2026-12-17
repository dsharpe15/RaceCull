import Foundation
import RaceCullCore
import SwiftUI
import UIKit

enum RunPhase: Equatable {
    case idle
    case scanning
    case running
    case pausing
    case paused
    case finished
}

@MainActor
final class CullSessionModel: ObservableObject {
    @Published var raceName: String
    @Published var sourceLabel = "No card selected"
    @Published var destinationLabel = ""
    @Published var useDefaultDestination: Bool
    @Published var dryRun: Bool
    @Published var phase: RunPhase = .idle
    @Published var processed = 0
    @Published var skipped = 0
    @Published var total = 0
    @Published var t1 = 0
    @Published var t2 = 0
    @Published var t3 = 0
    @Published var rejects = 0
    @Published var copied = 0
    @Published var copyFailures = 0
    @Published var currentFile = ""
    @Published var lastTier = ""
    @Published var lastGrade = 0.0
    @Published var elapsed: TimeInterval = 0
    @Published var photosPerSecond = 0.0
    @Published var eta: TimeInterval?
    @Published var status = "Pick the SD card’s DCIM folder, then tap Start. The card is only read."
    @Published var summary = ""
    @Published var modelNote = ConfigStore.modelNote(.builtIn)
    @Published var errorText: String?
    @Published var activeBucket: ReviewBucket?
    @Published var reviewByBucket: [ReviewBucket: [ReviewPhoto]] = [:]
    @Published var viewerMessage: String?
    @Published var rejectCopyCount = 0
    @Published var productionCopyCount = 0
    @Published var cleanupPrompt: CleanupPrompt?

    private var sourceURL: URL?
    private var customDestination: URL?
    private var accessingSource = false
    private var accessingDestination = false
    private let pause = PauseFlag()
    private var task: Task<Void, Never>?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var sessionCopiedKeys: Set<String> = []
    private var runFolder: URL?
    private var lastRunWasDry = true
    private var runFolderLabel = ""
    private var relocateInFlight = false

    var keepsScreenAwake: Bool { phase == .scanning || phase == .running || phase == .pausing }

    var startTitle: String {
        switch phase {
        case .running, .scanning: return "Pause"
        case .pausing: return "Pausing…"
        default: return "Start"
        }
    }

    var canStart: Bool { sourceURL != nil && phase != .pausing }

    var canOpenInFiles: Bool {
        runFolder != nil && !lastRunWasDry && (phase == .paused || phase == .finished)
    }

    var showClearRejects: Bool { cleanupAllowed && rejectCopyCount > 0 }

    var showDeleteProduction: Bool { cleanupAllowed && productionCopyCount > 0 }

    private var cleanupAllowed: Bool {
        switch phase {
        case .idle, .paused, .finished: return true
        case .scanning, .running, .pausing: return false
        }
    }

    func canReview(_ bucket: ReviewBucket) -> Bool {
        guard canOpenInFiles else { return false }
        switch bucket {
        case .t1: return t1 > 0
        case .t2: return t2 > 0
        case .t3: return t3 > 0
        case .rejects: return rejects > 0
        }
    }

    init() {
        let defaults = UserDefaults.standard
        raceName = defaults.string(forKey: BookmarkKey.raceName) ?? ""
        dryRun = defaults.bool(forKey: BookmarkKey.dryRun)
        if defaults.object(forKey: BookmarkKey.useDefaultDestination) == nil {
            useDefaultDestination = true
        } else {
            useDefaultDestination = defaults.bool(forKey: BookmarkKey.useDefaultDestination)
        }
        if let url = BookmarkStore.resolve(BookmarkKey.source) {
            sourceURL = url
            sourceLabel = url.lastPathComponent
        }
        if let url = BookmarkStore.resolve(BookmarkKey.destination) {
            customDestination = url
        }
        refreshDestinationLabel()
        modelNote = ConfigStore.modelNote(ConfigStore.loadModel(destination: nil))
        refreshFieldInventory()
    }

    func refreshDestinationLabel() {
        if useDefaultDestination {
            destinationLabel = Self.displayPath(root: "On My iPad → CullMaster", eventName: raceName)
        } else if let customDestination {
            destinationLabel = Self.displayPath(root: customDestination.lastPathComponent, eventName: raceName)
        } else {
            destinationLabel = "No folder selected"
        }
    }

    func rememberSettings() {
        UserDefaults.standard.set(raceName, forKey: BookmarkKey.raceName)
        UserDefaults.standard.set(dryRun, forKey: BookmarkKey.dryRun)
        UserDefaults.standard.set(useDefaultDestination, forKey: BookmarkKey.useDefaultDestination)
        refreshDestinationLabel()
        refreshFieldInventory()
    }

    func useAppFolder() {
        stopAccess(&accessingDestination, url: customDestination)
        useDefaultDestination = true
        BookmarkStore.clear(BookmarkKey.destination)
        rememberSettings()
    }

    func didPickSource(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else {
            errorText = "The card folder didn’t stay available. Pick it again."
            return
        }
        stopAccess(&accessingSource, url: sourceURL)
        sourceURL = url
        accessingSource = true
        sourceLabel = url.lastPathComponent
        try? BookmarkStore.save(url, key: BookmarkKey.source)
        errorText = nil
        status = "Card folder saved. Start will copy keepers off the card. Nothing on the card is deleted."
    }

    func didPickDestination(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else {
            errorText = "That folder didn’t stay available. Pick it again."
            return
        }
        stopAccess(&accessingDestination, url: customDestination)
        customDestination = url
        accessingDestination = true
        useDefaultDestination = false
        destinationLabel = url.lastPathComponent
        try? BookmarkStore.save(url, key: BookmarkKey.destination)
        rememberSettings()
    }

    func toggleRun() {
        switch phase {
        case .running, .scanning:
            pause.pause()
            phase = .pausing
            status = "Pausing after the current photo…"
        case .pausing:
            break
        default:
            start()
        }
    }

    func sceneChanged(_ phase: ScenePhase) {
        if phase == .background, keepsScreenAwake {
            if backgroundTask == .invalid {
                backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "RaceCull") { [weak self] in
                    Task { @MainActor in
                        self?.pause.pause()
                        self?.endBackgroundTask()
                    }
                }
            }
        } else if phase == .active {
            endBackgroundTask()
        }
    }

    private func start() {
        guard let sourceURL else {
            errorText = "Pick the SD card folder first."
            return
        }
        errorText = nil
        summary = ""
        pause.clear()
        guard let root = destinationRoot() else {
            errorText = "Pick a destination folder."
            return
        }
        let destination = DestinationLayout.runFolder(in: root, eventName: raceName)
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        } catch {
            errorText = "Couldn't create the run folder. \(error.localizedDescription)"
            return
        }
        guard beginAccess(sourceURL, flag: &accessingSource) else {
            errorText = "Can't read the card. Unplug and replug it, then pick the folder again."
            sourceLabel = "No card selected"
            self.sourceURL = nil
            return
        }
        if !useDefaultDestination {
            guard beginAccess(root, flag: &accessingDestination) else {
                errorText = "Can't write the destination folder. Pick it again."
                return
            }
        }
        rememberSettings()
        phase = .scanning
        status = "Scanning the card…"
        total = 0
        processed = 0
        skipped = 0
        sessionCopiedKeys.removeAll()
        reviewByBucket = [:]
        activeBucket = nil
        viewerMessage = nil
        runFolder = destination
        lastRunWasDry = dryRun
        if useDefaultDestination {
            runFolderLabel = Self.displayPath(root: "On My iPad → CullMaster", eventName: raceName)
        } else {
            runFolderLabel = Self.displayPath(root: root.lastPathComponent, eventName: raceName)
        }
        let race = raceName
        let dry = dryRun
        task = Task {
            let paused = await CullEngine.run(
                source: sourceURL,
                destination: destination,
                raceName: race,
                dryRun: dry,
                pause: pause
            ) { [weak self] event in
                await self?.apply(event)
            }
            await MainActor.run {
                if paused {
                    self.phase = .paused
                    self.status = "Paused. Start continues where you left off. Already logged photos are skipped."
                } else if !self.summary.isEmpty {
                    self.phase = .finished
                } else {
                    self.phase = .idle
                }
                if !dry {
                    self.refreshCopiedCatalog()
                }
                self.refreshFieldInventory()
                self.endBackgroundTask()
            }
        }
    }

    private func apply(_ event: EngineEvent) {
        switch event {
        case .scanning(let found):
            phase = .scanning
            total = found
            status = "Scanning the card… \(found) JPEGs"
        case .progress(let filename, let tier, let grade, let snapshot, let count, let elapsed, let copiedKey):
            phase = pause.isPaused ? .pausing : .running
            currentFile = filename
            lastTier = tier
            lastGrade = grade
            total = count
            processed = snapshot.scored
            skipped = snapshot.skipped
            copied = snapshot.copied
            copyFailures = snapshot.copyFailures
            t1 = snapshot.t1
            t2 = snapshot.t2
            t3 = snapshot.t3
            rejects = snapshot.rejects
            self.elapsed = elapsed
            if snapshot.scored > 0, elapsed > 0 {
                photosPerSecond = Double(snapshot.scored) / elapsed
                let remaining = max(0, count - snapshot.scored - snapshot.skipped)
                eta = (elapsed / Double(snapshot.scored)) * Double(remaining)
            }
            if let copiedKey {
                sessionCopiedKeys.insert(copiedKey)
            }
            if tier == "skip" {
                status = "Skipping photos already in the log."
            } else {
                status = "\(tier)  \(Int(grade.rounded()))"
            }
        case .status(let text):
            status = text
            if text.hasPrefix("Grade:") { modelNote = text }
            if text.contains("Couldn't") || text.contains("Stopped") { errorText = text }
        case .finished(let text):
            summary = text
            status = "Run logged. Summary is in the run folder."
        }
    }

    func openViewer(_ bucket: ReviewBucket) {
        guard phase == .paused || phase == .finished, !lastRunWasDry, runFolder != nil else { return }
        refreshCopiedCatalog()
        let photos = reviewByBucket[bucket] ?? []
        guard !photos.isEmpty else { return }
        viewerMessage = nil
        activeBucket = bucket
    }

    func closeViewer() {
        activeBucket = nil
        viewerMessage = nil
    }

    func copiedFileURL(for photo: ReviewPhoto) -> URL? {
        guard let runFolder else { return nil }
        return RunFolderPaths.fileURL(runFolder: runFolder, relativePath: photo.entry.destinationRelativePath)
    }

    /// Deletes the copied reject inside the run folder and records that in the manifest. The SD card is not opened.
    func deleteCopiedReject(_ photo: ReviewPhoto) {
        guard !relocateInFlight, let runFolder else { return }
        relocateInFlight = true
        defer { relocateInFlight = false }
        do {
            _ = try CopiedPhotoDeleter.deleteCopy(entry: photo.entry, runFolder: runFolder)
            viewerMessage = nil
            refreshCopiedCatalog()
            refreshFieldInventory()
        } catch {
            viewerMessage = "Couldn't delete that copy. The card was not changed."
        }
    }

    /// Moves the copied file inside the run folder and rewrites the manifest. The SD card is not opened.
    func relocate(_ photo: ReviewPhoto, to bucket: ReviewBucket) {
        guard !relocateInFlight, let runFolder else { return }
        if ReviewCatalog.bucket(of: photo.entry) == bucket {
            viewerMessage = nil
            return
        }
        relocateInFlight = true
        defer { relocateInFlight = false }
        do {
            _ = try CopiedPhotoMover.relocate(entry: photo.entry, to: bucket, runFolder: runFolder)
            viewerMessage = nil
            refreshCopiedCatalog()
            refreshFieldInventory()
        } catch {
            viewerMessage = "Couldn't move that photo. The card was not changed."
        }
    }

    func requestCleanup(_ scope: FieldCleanupScope) {
        guard cleanupAllowed, let folder = activeDestinationFolder() else { return }
        let plan = ProductionCleaner.plan(scope: scope, runFolder: folder)
        cleanupPrompt = CleanupPrompt(scope: scope, plan: plan, runFolder: folder)
    }

    func performCleanup(_ prompt: CleanupPrompt) {
        cleanupPrompt = nil
        do {
            let result = try ProductionCleaner.perform(prompt.plan, runFolder: prompt.runFolder)
            if sameFolder(prompt.runFolder, runFolder), !lastRunWasDry {
                if prompt.scope == .productionCopies, result.manifestReset {
                    sessionCopiedKeys.removeAll()
                    activeBucket = nil
                }
                refreshCopiedCatalog()
            }
            refreshFieldInventory()
            let size = ProductionCleaner.formatBytes(result.freedBytes)
            switch prompt.scope {
            case .rejects:
                status = "Cleared \(result.deletedCount) reject copies (\(size) freed). Your SD card is untouched."
            case .productionCopies:
                status = "Deleted \(result.deletedCount) production copies (\(size) freed). The next race starts fresh. Your SD card is untouched."
            }
            if result.failedCount > 0 {
                errorText = "\(result.failedCount) copies could not be removed. The card was not changed."
            } else {
                errorText = nil
            }
        } catch {
            errorText = "Couldn't clean up those copies. The card was not changed."
            refreshFieldInventory()
        }
    }

    func openInFiles() {
        guard canOpenInFiles, let runFolder else { return }
        let folder = URL(fileURLWithPath: runFolder.path, isDirectory: true)
        guard let url = FilesLink.shareddocumentsURL(for: folder) else {
            errorText = filesFallback
            return
        }
        errorText = nil
        let fallback = filesFallback
        UIApplication.shared.open(url, options: [:]) { [weak self] accepted in
            guard !accepted else { return }
            Task { @MainActor in
                self?.errorText = fallback
            }
        }
    }

    private var filesFallback: String {
        let place = runFolderLabel.isEmpty ? destinationLabel : runFolderLabel
        return "Couldn't open that folder in Files. Open the Files app and go to \(place)."
    }

    private func refreshCopiedCatalog() {
        guard let runFolder, !lastRunWasDry else {
            reviewByBucket = [:]
            return
        }
        let manifestURL = RunFolderPaths.manifestURL(runFolder: runFolder)
        guard let store = try? ManifestStore.load(from: manifestURL) else { return }
        let manager = FileManager.default
        let visible = store.entries.filter { entry in
            guard sessionCopiedKeys.contains(entry.key) else { return false }
            guard let url = RunFolderPaths.fileURL(runFolder: runFolder, relativePath: entry.destinationRelativePath) else {
                return false
            }
            return manager.fileExists(atPath: url.path)
        }
        var grouped: [ReviewBucket: [ReviewPhoto]] = [:]
        for bucket in ReviewBucket.allCases {
            grouped[bucket] = ReviewCatalog.photos(in: bucket, entries: visible)
        }
        reviewByBucket = grouped
        let counts = ReviewCatalog.counts(entries: visible)
        t1 = counts.t1
        t2 = counts.t2
        t3 = counts.t3
        rejects = counts.rejects
    }

    private func refreshFieldInventory() {
        guard cleanupAllowed, let folder = activeDestinationFolder() else {
            rejectCopyCount = 0
            productionCopyCount = 0
            return
        }
        let counts = ProductionCleaner.counts(runFolder: folder)
        rejectCopyCount = counts.rejects
        productionCopyCount = counts.production
    }

    private func destinationRoot() -> URL? {
        if useDefaultDestination { return ConfigStore.documentsURL() }
        return customDestination
    }

    private func activeDestinationFolder() -> URL? {
        guard let root = destinationRoot() else { return nil }
        if !useDefaultDestination {
            guard beginAccess(root, flag: &accessingDestination) else { return nil }
        }
        return DestinationLayout.runFolder(in: root, eventName: raceName)
    }

    private static func displayPath(root: String, eventName: String) -> String {
        if let folder = DestinationLayout.eventFolderName(eventName) {
            return "\(root) → \(folder)"
        }
        return root
    }

    private func sameFolder(_ lhs: URL, _ rhs: URL?) -> Bool {
        guard let rhs else { return false }
        return lhs.standardizedFileURL.resolvingSymlinksInPath().path
            == rhs.standardizedFileURL.resolvingSymlinksInPath().path
    }

    private func beginAccess(_ url: URL, flag: inout Bool) -> Bool {
        if flag { return true }
        let started = url.startAccessingSecurityScopedResource()
        if started { flag = true }
        // The app's own Documents folder returns false and is still writable.
        if url.path.hasPrefix(ConfigStore.documentsURL().path) { return true }
        return started
    }

    private func stopAccess(_ flag: inout Bool, url: URL?) {
        if flag, let url {
            url.stopAccessingSecurityScopedResource()
        }
        flag = false
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}

struct CleanupPrompt: Identifiable {
    let id = UUID()
    let scope: FieldCleanupScope
    let plan: FieldCleanupPlan
    let runFolder: URL

    var title: String {
        switch scope {
        case .rejects: return "Clear Rejects"
        case .productionCopies: return "Delete Production Copies"
        }
    }
}
