import Foundation
import RaceCullCore
import SwiftUI

enum TrainPhase: Equatable {
    case idle
    case running
    case finished
}

@MainActor
final class TrainModel: ObservableObject {
    @Published var keepersLabel = "No keepers folder"
    @Published var rejectsLabel = "No rejects folder"
    @Published var phase: TrainPhase = .idle
    @Published var progress = ""
    @Published var report = ""
    @Published var errorText: String?

    private var keepersURL: URL?
    private var rejectsURL: URL?
    private var accessingKeepers = false
    private var accessingRejects = false
    private let pause = PauseFlag()

    var keepsScreenAwake: Bool { phase == .running }

    init() {
        if let url = BookmarkStore.resolve(BookmarkKey.keepers) {
            keepersURL = url
            keepersLabel = url.lastPathComponent
        }
        if let url = BookmarkStore.resolve(BookmarkKey.rejects) {
            rejectsURL = url
            rejectsLabel = url.lastPathComponent
        }
    }

    func didPickKeepers(_ url: URL) {
        adopt(url, label: &keepersLabel, stored: &keepersURL, access: &accessingKeepers, key: BookmarkKey.keepers)
    }

    func didPickRejects(_ url: URL) {
        adopt(url, label: &rejectsLabel, stored: &rejectsURL, access: &accessingRejects, key: BookmarkKey.rejects)
    }

    func train() {
        guard let keepersURL, let rejectsURL else {
            errorText = "Pick a folder of past keepers and a folder of past rejects."
            return
        }
        errorText = nil
        report = ""
        pause.clear()
        phase = .running
        progress = "Reading folders…"
        let config = ConfigStore.loadAppConfig()
        Task {
            let result = await Self.fit(
                keepers: keepersURL,
                rejects: rejectsURL,
                config: config,
                pause: pause
            ) { [weak self] text in
                let model = self
                await MainActor.run { model?.progress = text }
            }
            switch result {
            case .success(let trained):
                do {
                    try ConfigStore.saveModel(trained.model)
                    let percent = String(format: "%.1f", trained.holdoutAccuracy * 100)
                    report = """
                    Saved racecull-model.json in the CullMaster folder in Files.

                    Holdout accuracy: \(percent)%
                    Train photos: \(trained.trainCount)
                    Holdout photos: \(trained.holdoutCount)
                    Keepers: \(trained.keeperCount)
                    Rejects: \(trained.rejectCount)

                    The 0–100 grade now uses these weights. Tier folders still follow the thresholds.
                    """
                    progress = "Training saved."
                    phase = .finished
                } catch {
                    errorText = "Training finished but the weights file didn't save. \(error.localizedDescription)"
                    phase = .idle
                }
            case .failure(let error):
                errorText = error.localizedDescription
                phase = .idle
                progress = ""
            }
        }
    }

    func resetWeights() {
        try? FileManager.default.removeItem(at: ConfigStore.appModelURL)
        report = "Back to the built-in grade weights. Thresholds are unchanged."
        phase = .finished
        errorText = nil
    }

    private func adopt(_ url: URL, label: inout String, stored: inout URL?, access: inout Bool, key: String) {
        guard url.startAccessingSecurityScopedResource() else {
            errorText = "That folder didn’t stay available. Pick it again."
            return
        }
        if access, let stored { stored.stopAccessingSecurityScopedResource() }
        stored = url
        access = true
        label = url.lastPathComponent
        try? BookmarkStore.save(url, key: key)
        errorText = nil
    }

    nonisolated private static func fit(
        keepers: URL,
        rejects: URL,
        config: CullConfig,
        pause: PauseFlag,
        progress: @escaping @Sendable (String) async -> Void
    ) async -> Result<TrainingReport, Error> {
        let keeperFiles = jpegs(in: keepers)
        let rejectFiles = jpegs(in: rejects)
        let total = keeperFiles.count + rejectFiles.count
        guard total > 0 else {
            return .failure(TrainError.notEnoughSamples(keepers: 0, rejects: 0, minimumPerClass: LogisticTrainer.minimumPerClass))
        }
        var rows: [TrainingExample] = []
        rows.reserveCapacity(total)
        var index = 0
        var unreadable = 0
        for (files, isKeeper) in [(keeperFiles, true), (rejectFiles, false)] {
            for url in files {
                if pause.isPaused { break }
                index += 1
                if index % 5 == 0 {
                    await progress("\(index) of \(total)")
                }
                let example: TrainingExample? = autoreleasepool { () -> TrainingExample? in
                    guard let decoded = try? ImageLoading.thumbnail(of: url, maxPixel: config.thumbnailMaxPixel) else {
                        return nil
                    }
                    let faces = (try? VisionFaceDetector.detect(in: decoded.color)) ?? []
                    let features = PhotoAnalyzer.analyze(image: decoded.gray, faces: faces, config: config)
                    return TrainingExample(inputs: GradeModel.inputs(features: features, config: config), isKeeper: isKeeper)
                }
                if let example {
                    rows.append(example)
                } else {
                    unreadable += 1
                }
            }
        }
        await progress("Fitting \(rows.count) photos…")
        do {
            let report = try LogisticTrainer.fit(rows)
            if unreadable > 0 {
                await progress("Fitting \(rows.count) photos. Skipped \(unreadable) unreadable files.")
            }
            return .success(report)
        } catch {
            return .failure(error)
        }
    }

    nonisolated private static func jpegs(in root: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator where DestinationLayout.isJPEG(filename: url.lastPathComponent) {
            files.append(url)
        }
        return files
    }
}
