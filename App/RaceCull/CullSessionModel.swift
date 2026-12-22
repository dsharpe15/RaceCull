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
    @Published var t1Rescue = 0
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
    @Published var viewerMessageIsError = true
    @Published var rejectCopyCount = 0
    @Published var productionCopyCount = 0
    @Published var cleanupPrompt: CleanupPrompt?
    @Published var showingCull = ""
    @Published var cardChoices: [OpenableCard] = []
    @Published var selectedCardFolder = ""
    @Published var newCardPrompt: NewCardPrompt?

    private var sourceURL: URL?
    private var customDestination: URL?
    private var accessingSource = false
    private var accessingDestination = false
    private let pause = PauseFlag()
    private var task: Task<Void, Never>?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var pauseCause: RunPauseCause?
    private var isForeground = true
    private var becomeActiveObserver: NSObjectProtocol?
    private var runFolder: URL?
    private var lastRunWasDry = true
    private var runFolderLabel = ""
    private var relocateInFlight = false
    private var lastCull: LastCullRecord?
    private var diskGeneration = 0
    private var diskTask: Task<Void, Never>?
    private var catalogs: [String: RestoredCull] = [:]
    private var reviewURLs: [ReviewBucket: [URL]] = [:]
    private var cleanupInFlight = false
    private var approvedNumber: Int?
    private var approvedSourcePath: String?
    private var approvedRaceName: String?
    private var pendingSourceURL: URL?
    private var pendingSourceIsCurrent = false
    private var acceptedNewCard = false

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
        case .t1Rescue: return t1Rescue > 0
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
        lastCull = LastCullStore.load(directory: supportDirectory())
        refreshDestinationLabel()
        modelNote = ConfigStore.modelNote(ConfigStore.loadModel(destination: nil))
        refreshOpenCullFromDisk(announce: true)
        becomeActiveObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.appBecameActive()
            }
        }
    }

    func refreshDestinationLabel() {
        let cardName = plannedCardName()
        if useDefaultDestination {
            destinationLabel = Self.displayPath(root: "On My iPad → CullMaster", eventName: raceName, cardName: cardName)
        } else if let customDestination {
            destinationLabel = Self.displayPath(root: customDestination.lastPathComponent, eventName: raceName, cardName: cardName)
        } else {
            destinationLabel = "No folder selected"
        }
    }

    func rememberSettings() {
        UserDefaults.standard.set(raceName, forKey: BookmarkKey.raceName)
        UserDefaults.standard.set(dryRun, forKey: BookmarkKey.dryRun)
        UserDefaults.standard.set(useDefaultDestination, forKey: BookmarkKey.useDefaultDestination)
        if let approvedRaceName, !CardFolders.sameRace(approvedRaceName, raceName) {
            clearApproval()
        }
        refreshDestinationLabel()
    }

    func useAppFolder() {
        stopAccess(&accessingDestination, url: customDestination)
        useDefaultDestination = true
        BookmarkStore.clear(BookmarkKey.destination)
        rememberSettings()
        refreshOpenCullFromDisk(announce: false)
    }

    func didPickSource(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else {
            errorText = "The card folder didn’t stay available. Pick it again."
            return
        }
        guard let root = destinationRoot() else {
            url.stopAccessingSecurityScopedResource()
            errorText = "Pick a destination folder."
            return
        }
        let sourcePath = CullPaths.canonicalPath(url.path)
        guard DestinationLayout.eventFolderName(raceName) != nil else {
            commitSource(url, alreadyAccessing: true)
            clearApproval()
            status = "Card folder saved. Start will copy keepers off the card. Nothing on the card is deleted."
            refreshDestinationLabel()
            return
        }
        let raceFolder = DestinationLayout.runFolder(in: root, eventName: raceName)
        let binding = bindingForForm()
        let decision = CardFolders.decidePick(
            raceName: raceName,
            raceFolder: raceFolder,
            newSourcePath: sourcePath,
            boundSourcePath: binding.source,
            boundRaceName: binding.race,
            boundRelativeFolder: binding.folder,
            boundIsLegacy: binding.legacy,
            destinationRoot: root
        )
        switch decision {
        case .automaticFirstCard:
            commitSource(url, alreadyAccessing: true)
            clearApproval()
            errorText = nil
            status = "Card folder saved. Start will copy keepers off the card. Nothing on the card is deleted."
            refreshDestinationLabel()
        case .resume(let info):
            commitSource(url, alreadyAccessing: true)
            clearApproval()
            errorText = nil
            status = "Same card. Start continues \(info.name). Nothing on the card is deleted."
            refreshDestinationLabel()
        case .confirmNext(let prompt):
            presentNewCard(prompt, source: url, isCurrentSource: false)
        }
    }

    func confirmNewCard() {
        guard let prompt = newCardPrompt, let url = pendingSourceURL, let root = destinationRoot() else { return }
        do {
            _ = try CardFolders.create(in: prompt.raceFolder, number: prompt.nextNumber)
        } catch {
            errorText = "Couldn't create Card \(prompt.nextNumber) folders."
            return
        }
        acceptedNewCard = true
        newCardPrompt = nil
        commitSource(url, alreadyAccessing: true)
        pendingSourceURL = nil
        pendingSourceIsCurrent = false
        acceptedNewCard = false
        let sourcePath = CullPaths.canonicalPath(url.path)
        approvedNumber = prompt.nextNumber
        approvedSourcePath = sourcePath
        approvedRaceName = prompt.raceName
        let cardURL = prompt.raceFolder.appendingPathComponent(CardFolders.displayName(number: prompt.nextNumber), isDirectory: true)
        let relative = CullPaths.relativePath(from: root, to: cardURL) ?? ""
        bindSource(
            relative: relative,
            name: CardFolders.displayName(number: prompt.nextNumber),
            number: prompt.nextNumber,
            legacy: false,
            sourcePath: sourcePath
        )
        errorText = nil
        status = "Card \(prompt.nextNumber) folders are ready. Tap Start. Nothing on the card is deleted."
        refreshDestinationLabel()
    }

    func cancelNewCard() {
        if acceptedNewCard { return }
        guard newCardPrompt != nil || pendingSourceURL != nil else { return }
        let hadPrompt = newCardPrompt != nil
        newCardPrompt = nil
        if let url = pendingSourceURL, !pendingSourceIsCurrent {
            url.stopAccessingSecurityScopedResource()
        }
        pendingSourceURL = nil
        pendingSourceIsCurrent = false
        guard hadPrompt else { return }
        if lastCull?.hasOpenCull == true, let name = lastCull?.openCardFolderName, !name.isEmpty {
            status = "Still on \(name)."
        } else {
            status = "No new card folder was created."
        }
    }

    func showCard(_ card: OpenableCard) {
        guard phase == .idle || phase == .paused || phase == .finished else { return }
        guard var record = lastCull, let root = root(forOpen: record) else { return }
        guard let folder = CullPaths.resolve(root: root, relativeFolder: card.relativeFolder) else { return }
        if let cached = catalogs[card.relativeFolder], cached.hasCopies {
            applyShownCard(card, record: &record, folder: folder, restored: cached)
            return
        }
        let generation = nextDiskGeneration()
        diskTask = Task.detached(priority: .userInitiated) {
            let restored = CullRestore.load(runFolder: folder)
            let counts = ProductionCleaner.counts(runFolder: folder)
            await MainActor.run {
                guard generation == self.diskGeneration else { return }
                guard restored.hasCopies else {
                    self.refreshOpenCullFromDisk(announce: false)
                    return
                }
                guard var latest = self.lastCull else { return }
                self.catalogs[card.relativeFolder] = restored
                self.applyShownCard(card, record: &latest, folder: folder, restored: restored)
                self.rejectCopyCount = counts.rejects
                self.productionCopyCount = counts.production
            }
        }
    }

    private func applyShownCard(
        _ card: OpenableCard,
        record: inout LastCullRecord,
        folder: URL,
        restored: RestoredCull
    ) {
        record.hasOpenCull = true
        record.openCardFolderName = card.name
        record.openCardNumber = card.isLegacy ? nil : card.number
        record.openIsLegacy = card.isLegacy
        record.openRelativeFolder = card.relativeFolder
        lastCull = record
        saveLastCull()
        applyRestored(restored, folder: folder, record: record, makeFinished: true)
        status = "Showing \(record.showingTitle)."
        selectedCardFolder = card.relativeFolder
        rejectCopyCount = restored.counts.rejects
        productionCopyCount = restored.counts.total
        refreshFieldInventory()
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
        refreshOpenCullFromDisk(announce: false)
    }

    func toggleRun() {
        switch phase {
        case .running, .scanning:
            pauseCause = .user
            pause.pause()
            phase = .pausing
            status = "Pausing after the current photo…"
        case .pausing:
            break
        default:
            pauseCause = nil
            start()
        }
    }

    func sceneChanged(_ phase: ScenePhase) {
        if phase == .background {
            isForeground = false
            beginRunBackgroundTaskIfNeeded()
        } else if phase == .active {
            appBecameActive()
        }
    }

    private func beginRunBackgroundTaskIfNeeded() {
        guard keepsScreenAwake, backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "RaceCull") { [weak self] in
            Task { @MainActor in
                self?.backgroundTimeExpired()
            }
        }
    }

    private func backgroundTimeExpired() {
        pauseCause = RunPausePolicy.causeAfterBackgroundExpiration(current: pauseCause)
        if RunPausePolicy.shouldPauseWhenBackgroundTimeExpires(isRunning: keepsScreenAwake),
           pauseCause == .background {
            pause.pause()
            if phase == .running || phase == .scanning {
                phase = .pausing
                status = "Pausing while CullMaster is in the background…"
            }
        }
        endBackgroundTask()
    }

    private func appBecameActive() {
        isForeground = true
        endBackgroundTask()
        resumeIfBackgroundPaused()
    }

    private func resumeIfBackgroundPaused() {
        guard RunPausePolicy.shouldAutoResume(
            cause: pauseCause,
            isPaused: phase == .paused,
            isForeground: isForeground
        ) else { return }
        pauseCause = nil
        status = "Continuing where you left off."
        start()
    }

    private func start() {
        guard let sourceURL else {
            errorText = "Pick the SD card folder first."
            return
        }
        errorText = nil
        summary = ""
        pause.clear()
        _ = nextDiskGeneration()
        guard let root = destinationRoot() else {
            errorText = "Pick a destination folder."
            return
        }
        let sourcePath = CullPaths.canonicalPath(sourceURL.path)
        let binding = bindingForForm()
        let placement = CardFolders.placementForRun(
            raceName: raceName,
            destinationRoot: root,
            sourcePath: sourcePath,
            boundSourcePath: binding.source,
            boundRaceName: binding.race,
            boundRelativeFolder: binding.folder,
            boundIsLegacy: binding.legacy,
            approvedNumber: currentApprovedNumber(sourcePath: sourcePath)
        )
        let destination: URL
        let info: CardFolderInfo?
        switch placement {
        case .needsConfirmation(let prompt):
            presentNewCard(prompt, source: sourceURL, isCurrentSource: true)
            return
        case .flat(let url):
            destination = url
            info = nil
            do {
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            } catch {
                errorText = "Couldn't create the run folder. \(error.localizedDescription)"
                return
            }
        case .ready(let card):
            info = card
            destination = card.url
            do {
                if card.isLegacy {
                    try FileManager.default.createDirectory(at: card.url, withIntermediateDirectories: true)
                } else if let number = card.number {
                    _ = try CardFolders.create(in: card.url.deletingLastPathComponent(), number: number)
                }
            } catch {
                errorText = card.isLegacy
                    ? "Couldn't create the run folder. \(error.localizedDescription)"
                    : "Couldn't create \(card.name) folders."
                return
            }
        }
        let saved = lastCull ?? .empty
        let dryOnAnotherDestination = dryRun && saved.hasOpenCull && saved.usesDefaultDestination != useDefaultDestination
        if !dryOnAnotherDestination {
            noteRunDestination(destination: destination, root: root, info: info, sourcePath: sourcePath, openedCull: false)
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
        if !dryRun && !dryOnAnotherDestination {
            noteRunDestination(destination: destination, root: root, info: info, sourcePath: sourcePath, openedCull: true)
        }
        rememberSettings()
        clearApproval()
        pauseCause = nil
        phase = .scanning
        status = "Scanning the card…"
        total = 0
        processed = 0
        skipped = 0
        let seed = ResumeCounts.seed(runFolder: destination, dryRun: dryRun)
        t1 = seed.t1
        t1Rescue = seed.t1Rescue
        t2 = seed.t2
        t3 = seed.t3
        rejects = seed.rejects
        reviewByBucket = [:]
        reviewURLs = [:]
        catalogs = [:]
        activeBucket = nil
        viewerMessage = nil
        runFolder = destination
        lastRunWasDry = dryRun
        let cardLabel = (info?.isLegacy == false) ? info?.name : nil
        if useDefaultDestination {
            runFolderLabel = Self.displayPath(root: "On My iPad → CullMaster", eventName: raceName, cardName: cardLabel)
        } else {
            runFolderLabel = Self.displayPath(root: root.lastPathComponent, eventName: raceName, cardName: cardLabel)
        }
        showingCull = cullTitle(info: info)
        if !dryRun {
            selectedCardFolder = CullPaths.relativePath(from: root, to: destination) ?? ""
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
                    if self.pauseCause == .background {
                        self.status = "Paused while CullMaster was in the background."
                        self.resumeIfBackgroundPaused()
                    } else {
                        self.status = "Paused. Start continues where you left off. Already logged photos are skipped."
                    }
                } else if !self.summary.isEmpty {
                    self.phase = .finished
                } else {
                    self.phase = .idle
                }
                if !dry {
                    self.refreshOpenCullFromDisk(announce: false)
                } else {
                    self.refreshFieldInventory()
                }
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
        case .progress(let filename, let tier, let grade, let snapshot, let count, let elapsed, _):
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
            t1Rescue = snapshot.t1Rescue
            t2 = snapshot.t2
            t3 = snapshot.t3
            rejects = snapshot.rejects
            self.elapsed = elapsed
            if snapshot.scored > 0, elapsed > 0 {
                photosPerSecond = Double(snapshot.scored) / elapsed
                let remaining = max(0, count - snapshot.scored - snapshot.skipped)
                eta = (elapsed / Double(snapshot.scored)) * Double(remaining)
            }
            if filename.isEmpty {
                status = "Scanning the card… \(count) JPEGs"
            } else if tier == "skip" {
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
        let photos = reviewByBucket[bucket] ?? []
        guard !photos.isEmpty else { return }
        viewerMessage = nil
        viewerMessageIsError = true
        activeBucket = bucket
    }

    func reviewPages(for bucket: ReviewBucket) -> [(ReviewPhoto, URL)] {
        let photos = reviewByBucket[bucket] ?? []
        let urls = reviewURLs[bucket] ?? []
        if urls.count == photos.count {
            return Array(zip(photos, urls))
        }
        return photos.compactMap { photo in
            guard let url = copiedFileURL(for: photo) else { return nil }
            return (photo, url)
        }
    }

    func closeViewer() {
        activeBucket = nil
        viewerMessage = nil
        viewerMessageIsError = true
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
            viewerMessageIsError = true
            removeCachedPhoto(photo, from: .rejects)
            refreshFieldInventory()
        } catch {
            viewerMessage = "Couldn't delete that copy. The card was not changed."
            viewerMessageIsError = true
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
            let updated = try CopiedPhotoMover.relocate(entry: photo.entry, to: bucket, runFolder: runFolder)
            viewerMessage = nil
            viewerMessageIsError = true
            moveCachedPhoto(photo, to: bucket, updated: updated)
            refreshFieldInventory()
        } catch {
            viewerMessage = "Couldn't move that photo. The card was not changed."
            viewerMessageIsError = true
        }
    }

    /// Writes a crop of the copied JPEG into T1Rescue. The original copy stays in its current folder, and the SD card stays untouched.
    /// The write stays off the main thread. The in-memory catalog is updated in place so the Run screen T1Rescue count moves without a folder re-scan.
    func saveCrop(photo: ReviewPhoto, jpegData: Data) async -> Bool {
        guard let runFolder else { return false }
        let entry = photo.entry
        do {
            let saved = try await Task.detached(priority: .userInitiated) {
                try CopiedPhotoCropper.save(jpegData: jpegData, from: entry, runFolder: runFolder)
            }.value
            insertCachedCrop(saved, into: CopiedPhotoCropper.destinationBucket)
            viewerMessage = "Saved to T1Rescue"
            viewerMessageIsError = false
            refreshFieldInventory()
            return true
        } catch {
            viewerMessage = "Couldn't save that crop. The card was not changed."
            viewerMessageIsError = true
            return false
        }
    }

    func requestCleanup(_ scope: FieldCleanupScope) {
        guard cleanupAllowed, !cleanupInFlight, let folder = runFolder else { return }
        cleanupInFlight = true
        Task.detached(priority: .userInitiated) {
            let plan = ProductionCleaner.plan(scope: scope, runFolder: folder)
            await MainActor.run {
                self.cleanupInFlight = false
                guard self.cleanupAllowed, self.sameFolder(folder, self.runFolder) else { return }
                self.cleanupPrompt = CleanupPrompt(scope: scope, plan: plan, runFolder: folder)
            }
        }
    }

    func performCleanup(_ prompt: CleanupPrompt) {
        cleanupPrompt = nil
        guard !cleanupInFlight else { return }
        cleanupInFlight = true
        status = prompt.scope == .rejects ? "Clearing reject copies…" : "Deleting production copies…"
        Task.detached(priority: .userInitiated) {
            do {
                let result = try ProductionCleaner.perform(prompt.plan, runFolder: prompt.runFolder)
                await MainActor.run {
                    self.cleanupInFlight = false
                    if self.sameFolder(prompt.runFolder, self.runFolder) {
                        if prompt.scope == .productionCopies, result.manifestReset {
                            self.activeBucket = nil
                        }
                    }
                    self.refreshOpenCullFromDisk(announce: false)
                    let size = ProductionCleaner.formatBytes(result.freedBytes)
                    switch prompt.scope {
                    case .rejects:
                        self.status = "Cleared \(result.deletedCount) reject copies (\(size) freed). Your SD card is untouched."
                    case .productionCopies:
                        self.status = "Deleted \(result.deletedCount) production copies (\(size) freed). The next race starts fresh. Your SD card is untouched."
                    }
                    if result.failedCount > 0 {
                        self.errorText = "\(result.failedCount) copies could not be removed. The card was not changed."
                    } else {
                        self.errorText = nil
                    }
                }
            } catch {
                await MainActor.run {
                    self.cleanupInFlight = false
                    self.errorText = "Couldn't clean up those copies. The card was not changed."
                    self.refreshOpenCullFromDisk(announce: false)
                }
            }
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

    private func refreshFieldInventory() {
        guard cleanupAllowed, let folder = runFolder else {
            rejectCopyCount = 0
            productionCopyCount = 0
            return
        }
        Task.detached(priority: .utility) {
            let counts = ProductionCleaner.counts(runFolder: folder)
            await MainActor.run {
                guard self.sameFolder(folder, self.runFolder) else { return }
                self.rejectCopyCount = counts.rejects
                self.productionCopyCount = counts.production
            }
        }
    }

    private func destinationRoot() -> URL? {
        if useDefaultDestination { return ConfigStore.documentsURL() }
        return customDestination
    }

    private static func displayPath(root: String, eventName: String, cardName: String?) -> String {
        var text = root
        if let folder = DestinationLayout.eventFolderName(eventName) {
            text += " → \(folder)"
        }
        if let cardName, !cardName.isEmpty {
            text += " → \(cardName)"
        }
        return text
    }

    private struct FormBinding {
        var source = ""
        var race = ""
        var folder = ""
        var legacy = false
    }

    private func bindingForForm() -> FormBinding {
        guard let record = lastCull else { return FormBinding() }
        guard record.boundUsesDefaultDestination == useDefaultDestination else { return FormBinding() }
        return FormBinding(
            source: record.boundSourcePath,
            race: record.boundRaceName,
            folder: record.boundRelativeFolder,
            legacy: record.boundIsLegacy
        )
    }

    private func currentApprovedNumber(sourcePath: String) -> Int? {
        guard let approvedNumber, approvedNumber > 0,
              let approvedRaceName, let approvedSourcePath else { return nil }
        guard CardFolders.sameRace(approvedRaceName, raceName) else { return nil }
        guard CullPaths.samePath(approvedSourcePath, sourcePath) else { return nil }
        return approvedNumber
    }

    private func clearApproval() {
        approvedNumber = nil
        approvedSourcePath = nil
        approvedRaceName = nil
    }

    private func plannedCardName() -> String? {
        guard let root = destinationRoot() else { return nil }
        let sourcePath = sourceURL.map { CullPaths.canonicalPath($0.path) } ?? ""
        let binding = bindingForForm()
        return CardFolders.plannedCardName(
            raceName: raceName,
            destinationRoot: root,
            sourcePath: sourcePath,
            boundSourcePath: binding.source,
            boundRaceName: binding.race,
            boundRelativeFolder: binding.folder,
            boundIsLegacy: binding.legacy,
            approvedNumber: currentApprovedNumber(sourcePath: sourcePath)
        )
    }

    private func presentNewCard(_ prompt: CardPrompt, source: URL, isCurrentSource: Bool) {
        guard let root = destinationRoot() else {
            if !isCurrentSource {
                source.stopAccessingSecurityScopedResource()
            }
            return
        }
        pendingSourceURL = source
        pendingSourceIsCurrent = isCurrentSource
        let raceFolder = DestinationLayout.runFolder(in: root, eventName: raceName)
        newCardPrompt = NewCardPrompt(
            title: prompt.title,
            message: prompt.message,
            confirmTitle: prompt.confirmTitle,
            cancelTitle: prompt.cancelTitle,
            nextNumber: prompt.nextNumber,
            raceName: raceName,
            raceFolder: raceFolder
        )
    }

    private func commitSource(_ url: URL, alreadyAccessing: Bool) {
        if !alreadyAccessing {
            guard url.startAccessingSecurityScopedResource() else {
                errorText = "The card folder didn’t stay available. Pick it again."
                return
            }
        }
        if sourceURL?.standardizedFileURL.path != url.standardizedFileURL.path {
            stopAccess(&accessingSource, url: sourceURL)
        }
        sourceURL = url
        accessingSource = true
        sourceLabel = url.lastPathComponent
        try? BookmarkStore.save(url, key: BookmarkKey.source)
        errorText = nil
    }

    private func bindSource(relative: String, name: String, number: Int?, legacy: Bool, sourcePath: String) {
        var record = lastCull ?? .empty
        let flat = DestinationLayout.eventFolderName(raceName) == nil
        record.boundSourcePath = sourcePath
        record.boundSourceLabel = sourceLabel
        record.boundRaceName = flat ? "" : raceName
        record.boundRelativeFolder = relative
        record.boundCardFolderName = flat ? "" : name
        record.boundCardNumber = flat || legacy ? nil : number
        record.boundIsLegacy = flat ? false : legacy
        record.boundUsesDefaultDestination = useDefaultDestination
        lastCull = record
        saveLastCull()
    }

    private func noteRunDestination(
        destination: URL,
        root: URL,
        info: CardFolderInfo?,
        sourcePath: String,
        openedCull: Bool
    ) {
        var record = lastCull ?? .empty
        let relative = CullPaths.relativePath(from: root, to: destination) ?? ""
        let legacy = info?.isLegacy ?? false
        let number = legacy ? nil : info?.number
        let name = info?.name ?? ""
        if openedCull {
            record.hasOpenCull = true
            record.openRaceName = raceName
            record.openCardFolderName = name
            record.openCardNumber = number
            record.openIsLegacy = legacy
            record.openRelativeFolder = relative
            record.usesDefaultDestination = useDefaultDestination
        }
        let flat = DestinationLayout.eventFolderName(raceName) == nil
        record.boundSourcePath = sourcePath
        record.boundSourceLabel = sourceLabel
        record.boundRaceName = flat ? "" : raceName
        record.boundRelativeFolder = relative
        record.boundCardFolderName = flat ? "" : name
        record.boundCardNumber = flat || legacy ? nil : number
        record.boundIsLegacy = flat ? false : legacy
        record.boundUsesDefaultDestination = useDefaultDestination
        lastCull = record
        saveLastCull()
    }

    private func cullTitle(info: CardFolderInfo?) -> String {
        let race = raceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let card = info?.name ?? ""
        if !race.isEmpty, !card.isEmpty { return "\(race) · \(card)" }
        if !race.isEmpty { return race }
        if !card.isEmpty { return card }
        return "Last cull"
    }

    private func refreshOpenCullFromDisk(announce: Bool) {
        guard phase == .idle || phase == .paused || phase == .finished else { return }
        let record = lastCull ?? .empty
        guard let openRoot = root(forOpen: record) else {
            if announce {
                status = "The last cull’s folder isn’t available."
            }
            return
        }
        let boundRoot = root(forBound: record)
        let formRoot = destinationRoot()
        let race = raceName
        let usesDefault = useDefaultDestination
        let generation = nextDiskGeneration()
        diskTask = Task.detached(priority: .userInitiated) {
            let snapshot = LastCullLibrary.loadOpenSnapshot(
                record: record,
                raceName: race,
                openRoot: openRoot,
                boundRoot: boundRoot,
                formRoot: formRoot,
                usesDefaultDestination: usesDefault
            )
            await MainActor.run {
                guard generation == self.diskGeneration else { return }
                guard self.phase == .idle || self.phase == .paused || self.phase == .finished else { return }
                self.applySnapshot(snapshot, announce: announce)
            }
        }
    }

    private func applySnapshot(_ snapshot: OpenCullSnapshot, announce: Bool) {
        catalogs = snapshot.catalogs
        if snapshot.shouldClearStore {
            lastCull = nil
            try? LastCullStore.clear(directory: supportDirectory())
        } else {
            lastCull = snapshot.record
            saveLastCull()
        }
        if let folder = snapshot.folder, snapshot.record.hasOpenCull {
            let wasPaused = phase == .paused
            applyRestored(snapshot.restored, folder: folder, record: snapshot.record, makeFinished: !wasPaused)
            cardChoices = snapshot.cards
            rejectCopyCount = snapshot.fieldCounts.rejects
            productionCopyCount = snapshot.fieldCounts.production
            if announce {
                if sourceURL == nil {
                    status = "Last cull is open. Tap T1, T1Rescue, T2, T3, or Rejects."
                } else {
                    status = "Showing \(snapshot.record.showingTitle)."
                }
            }
        } else {
            clearOpenViewer()
        }
    }

    private func applyRestored(_ restored: RestoredCull, folder: URL, record: LastCullRecord, makeFinished: Bool) {
        if runFolder?.standardizedFileURL.path != folder.standardizedFileURL.path {
            activeBucket = nil
            viewerMessage = nil
        }
        runFolder = folder
        lastRunWasDry = false
        if makeFinished { phase = .finished }
        reviewByBucket = restored.photos
        reviewURLs = restored.urls
        t1 = restored.counts.t1
        t1Rescue = restored.counts.t1Rescue
        t2 = restored.counts.t2
        t3 = restored.counts.t3
        rejects = restored.counts.rejects
        showingCull = record.showingTitle
        selectedCardFolder = record.openRelativeFolder
        let cardLabel = record.openIsLegacy ? nil : (record.openCardFolderName.isEmpty ? nil : record.openCardFolderName)
        let rootName = record.usesDefaultDestination
            ? "On My iPad → CullMaster"
            : (customDestination?.lastPathComponent ?? "Folder")
        runFolderLabel = Self.displayPath(root: rootName, eventName: record.openRaceName, cardName: cardLabel)
    }

    private func clearOpenViewer() {
        runFolder = nil
        lastRunWasDry = true
        if phase == .finished || phase == .idle || phase == .paused {
            phase = .idle
        }
        t1 = 0
        t1Rescue = 0
        t2 = 0
        t3 = 0
        rejects = 0
        reviewByBucket = [:]
        reviewURLs = [:]
        catalogs = [:]
        showingCull = ""
        cardChoices = []
        selectedCardFolder = ""
        activeBucket = nil
        viewerMessage = nil
        rejectCopyCount = 0
        productionCopyCount = 0
    }

    private func nextDiskGeneration() -> Int {
        diskGeneration += 1
        diskTask?.cancel()
        return diskGeneration
    }

    private func removeCachedPhoto(_ photo: ReviewPhoto, from bucket: ReviewBucket) {
        var photos = reviewByBucket[bucket] ?? []
        guard let index = photos.firstIndex(where: { $0.id == photo.id }) else { return }
        photos.remove(at: index)
        reviewByBucket[bucket] = photos
        var urls = reviewURLs[bucket] ?? []
        if urls.indices.contains(index) {
            urls.remove(at: index)
            reviewURLs[bucket] = urls
        }
        recountFromCatalog()
        storeCatalogForOpenCard()
    }

    private func moveCachedPhoto(_ photo: ReviewPhoto, to bucket: ReviewBucket, updated: ManifestEntry) {
        guard let from = ReviewCatalog.bucket(of: photo.entry) else { return }
        var urlByID: [String: URL] = [:]
        for group in ReviewBucket.allCases {
            let photos = reviewByBucket[group] ?? []
            let urls = reviewURLs[group] ?? []
            for (item, url) in zip(photos, urls) {
                urlByID[item.id] = url
            }
        }
        var source = reviewByBucket[from] ?? []
        if let index = source.firstIndex(where: { $0.id == photo.id }) {
            source.remove(at: index)
            reviewByBucket[from] = source
            reviewURLs[from] = source.compactMap { urlByID[$0.id] }
        }
        let moved = ReviewPhoto(entry: updated)
        var destination = reviewByBucket[bucket] ?? []
        destination.append(moved)
        destination.sort { lhs, rhs in
            let order = lhs.copiedFilename.localizedStandardCompare(rhs.copiedFilename)
            if order == .orderedSame { return lhs.id < rhs.id }
            return order == .orderedAscending
        }
        reviewByBucket[bucket] = destination
        if let folder = runFolder,
           let url = RunFolderPaths.fileURL(runFolder: folder, relativePath: updated.destinationRelativePath) {
            urlByID[moved.id] = url
        }
        reviewURLs[bucket] = destination.compactMap { urlByID[$0.id] }
        recountFromCatalog()
        storeCatalogForOpenCard()
    }

    private func insertCachedCrop(_ entry: ManifestEntry, into bucket: ReviewBucket) {
        var urlByID: [String: URL] = [:]
        let previousPhotos = reviewByBucket[bucket] ?? []
        let previousURLs = reviewURLs[bucket] ?? []
        for (item, url) in zip(previousPhotos, previousURLs) {
            urlByID[item.id] = url
        }
        let photo = ReviewPhoto(entry: entry)
        var photos = previousPhotos
        photos.append(photo)
        photos.sort { lhs, rhs in
            let order = lhs.copiedFilename.localizedStandardCompare(rhs.copiedFilename)
            if order == .orderedSame { return lhs.id < rhs.id }
            return order == .orderedAscending
        }
        reviewByBucket[bucket] = photos
        if let folder = runFolder,
           let url = RunFolderPaths.fileURL(runFolder: folder, relativePath: entry.destinationRelativePath) {
            urlByID[photo.id] = url
        }
        reviewURLs[bucket] = photos.compactMap { item in
            if let known = urlByID[item.id] { return known }
            guard let folder = runFolder else { return nil }
            return RunFolderPaths.fileURL(runFolder: folder, relativePath: item.entry.destinationRelativePath)
        }
        recountFromCatalog()
        storeCatalogForOpenCard()
    }

    private func recountFromCatalog() {
        t1 = reviewByBucket[.t1]?.count ?? 0
        t1Rescue = reviewByBucket[.t1Rescue]?.count ?? 0
        t2 = reviewByBucket[.t2]?.count ?? 0
        t3 = reviewByBucket[.t3]?.count ?? 0
        rejects = reviewByBucket[.rejects]?.count ?? 0
    }

    private func storeCatalogForOpenCard() {
        guard !selectedCardFolder.isEmpty || runFolder != nil else { return }
        let restored = RestoredCull(
            counts: TierCounts(t1: t1, t1Rescue: t1Rescue, t2: t2, t3: t3, rejects: rejects),
            photos: reviewByBucket,
            urls: reviewURLs,
            hasCopies: t1 + t1Rescue + t2 + t3 + rejects > 0
        )
        catalogs[selectedCardFolder] = restored
        if !restored.hasCopies {
            refreshOpenCullFromDisk(announce: false)
        }
    }

    private func root(forOpen record: LastCullRecord) -> URL? {
        if record.usesDefaultDestination { return ConfigStore.documentsURL() }
        guard ensureCustomAccess() else { return nil }
        return customDestination
    }

    private func root(forBound record: LastCullRecord) -> URL? {
        if record.boundUsesDefaultDestination { return ConfigStore.documentsURL() }
        guard ensureCustomAccess() else { return nil }
        return customDestination
    }

    private func ensureCustomAccess() -> Bool {
        guard let customDestination else { return false }
        return beginAccess(customDestination, flag: &accessingDestination)
    }

    private func supportDirectory() -> URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CullMaster", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func saveLastCull() {
        guard let lastCull else { return }
        try? LastCullStore.save(lastCull, directory: supportDirectory())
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

struct NewCardPrompt: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let confirmTitle: String
    let cancelTitle: String
    let nextNumber: Int
    let raceName: String
    let raceFolder: URL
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
