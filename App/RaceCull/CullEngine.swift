import Foundation
import RaceCullCore

struct SourceFile: Sendable {
    var url: URL
    var relativePath: String
}

struct LogSnapshot: Sendable {
    var scored: Int
    var skipped: Int
    var copied: Int
    var renamed: Int
    var copyFailures: Int
    var t1: Int
    var t1Rescue: Int
    var t2: Int
    var t3: Int
    var rejects: Int
}

enum EngineEvent: Sendable {
    case scanning(Int)
    case progress(filename: String, tier: String, grade: Double, snapshot: LogSnapshot, total: Int, elapsed: TimeInterval, copiedKey: String?)
    case status(String)
    case finished(String)
}

final class PauseFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var paused = false

    func pause() {
        lock.lock()
        paused = true
        lock.unlock()
    }

    func clear() {
        lock.lock()
        paused = false
        lock.unlock()
    }

    var isPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return paused
    }
}

actor RunLog {
    let destination: URL
    private var manifest: ManifestStore
    private let csv: LineAppender
    private let manifestFile: LineAppender
    private var usedNames: [String: Set<String>] = [:]
    private var scored = 0
    private var skipped = 0
    private var copied = 0
    private var renamed = 0
    private var copyFailures = 0
    private var t1 = 0
    private var t1Rescue = 0
    private var t2 = 0
    private var t3 = 0
    private var rejects = 0

    init(destination: URL, dryRun: Bool) throws {
        self.destination = destination
        let logs = destination.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let manifestURL = logs.appendingPathComponent(DestinationLayout.manifestFileName)
        manifest = try ManifestStore.load(from: manifestURL)
        csv = try LineAppender(creatingAt: logs.appendingPathComponent(DestinationLayout.csvFileName), header: FeatureCSV.header)
        manifestFile = try LineAppender(creatingAt: manifestURL)
        let seed = ResumeCounts.seed(runFolder: destination, manifest: manifest, dryRun: dryRun)
        t1 = seed.t1
        t1Rescue = seed.t1Rescue
        t2 = seed.t2
        t3 = seed.t3
        rejects = seed.rejects
    }

    func shouldSkip(_ key: String, dryRun: Bool) -> Bool {
        manifest.shouldSkip(key: key, dryRun: dryRun)
    }

    /// Filename and size only. A true result means the EXIF header should be read before any full JPEG read.
    func needsSkipConfirmation(filename: String, fileSize: Int64, dryRun: Bool) -> Bool {
        LoggedPhotoSkip.needsHeader(store: manifest, filename: filename, fileSize: fileSize, dryRun: dryRun)
    }

    func skip() -> LogSnapshot {
        skipped += 1
        return snapshot()
    }

    func current() -> LogSnapshot {
        snapshot()
    }

    /// Reserves a destination file name. The card is never the destination of this call.
    func reserve(folder: String, filename: String, dryRun: Bool) -> String {
        if usedNames[folder] == nil {
            let directory = destination.appendingPathComponent(folder, isDirectory: true)
            let existing = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            usedNames[folder] = Set(existing)
        }
        let chosen = DestinationLayout.uniqueFilename(preferred: filename, used: usedNames[folder] ?? [])
        usedNames[folder, default: []].insert(chosen)
        return chosen
    }

    func record(
        file: SourceFile,
        header: PhotoHeader,
        key: PhotoKey,
        features: PhotoFeatures,
        decision: CullDecision,
        destinationName: String,
        dryRun: Bool,
        copyFailed: Bool
    ) throws -> LogSnapshot {
        let processedAt = ISO8601DateFormatter().string(from: Date())
        let relative = dryRun ? "" : "\(decision.folder)/\(destinationName)"
        let entry = ManifestEntry(
            filename: key.filename,
            dateTimeOriginal: key.dateTimeOriginal,
            fileSize: key.fileSize,
            key: key.value,
            sourceRelativePath: file.relativePath,
            tier: decision.tier.rawValue,
            destinationRelativePath: relative,
            grade: decision.grade,
            primaryReason: decision.primaryReason?.rawValue ?? "",
            secondaryReasons: decision.secondaryReasons.map(\.rawValue),
            closenessToT3: decision.closenessToT3,
            exposureDirection: decision.exposureDirection.rawValue,
            dryRun: dryRun,
            processedAt: processedAt
        )
        let row = FeatureLogRow(
            filename: key.filename,
            key: key.value,
            dateTimeOriginal: key.dateTimeOriginal,
            fileSize: key.fileSize,
            pixelWidth: header.pixelWidth,
            pixelHeight: header.pixelHeight,
            features: features,
            decision: decision,
            dryRun: dryRun,
            processedAt: processedAt
        )
        try csv.append(FeatureCSV.line(row))
        try manifestFile.append(entry)
        manifest.upsert(entry)
        scored += 1
        if copyFailed {
            copyFailures += 1
        } else if !dryRun {
            copied += 1
            if destinationName.caseInsensitiveCompare(key.filename) != .orderedSame {
                renamed += 1
            }
        }
        let next = ResumeCounts.adding(decision.tier.rawValue, to: TierCounts(
            t1: t1,
            t1Rescue: t1Rescue,
            t2: t2,
            t3: t3,
            rejects: rejects
        ))
        t1 = next.t1
        t1Rescue = next.t1Rescue
        t2 = next.t2
        t3 = next.t3
        rejects = next.rejects
        return snapshot()
    }

    func writeSummary(timing: RunTiming) throws -> String {
        let text = SummaryLog.render(entries: manifest.entries, timing: timing)
        let url = destination.appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent(DestinationLayout.summaryFileName)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return text
    }

    func close() throws {
        try csv.close()
        try manifestFile.close()
    }

    private func snapshot() -> LogSnapshot {
        LogSnapshot(
            scored: scored,
            skipped: skipped,
            copied: copied,
            renamed: renamed,
            copyFailures: copyFailures,
            t1: t1,
            t1Rescue: t1Rescue,
            t2: t2,
            t3: t3,
            rejects: rejects
        )
    }
}

enum CullEngine {
    /// Returns true when the run stopped because it was paused.
    static func run(
        source: URL,
        destination: URL,
        raceName: String,
        dryRun: Bool,
        pause: PauseFlag,
        onEvent: @escaping @Sendable (EngineEvent) async -> Void
    ) async -> Bool {
        let config = ConfigStore.loadForRun(destination: destination)
        let model = ConfigStore.loadModel(destination: destination)
        let logs = destination.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        if let data = try? CullConfig.prettyJSON(config) {
            try? data.write(to: logs.appendingPathComponent(DestinationLayout.usedConfigFileName), options: .atomic)
        }

        await onEvent(.status(ConfigStore.modelNote(model)))
        var files: [SourceFile] = []
        let rootPath = source.standardizedFileURL.path
        if let enumerator = FileManager.default.enumerator(
            at: source,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) {
            while let item = enumerator.nextObject() as? URL {
                if pause.isPaused { return true }
                guard DestinationLayout.isJPEG(filename: item.lastPathComponent) else { continue }
                let full = item.standardizedFileURL.path
                let relative = full.hasPrefix(rootPath + "/") ? String(full.dropFirst(rootPath.count + 1)) : item.lastPathComponent
                files.append(SourceFile(url: item, relativePath: relative))
                if files.count % 400 == 0 {
                    await onEvent(.scanning(files.count))
                    await Task.yield()
                }
            }
        }
        files.sort { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
        await onEvent(.scanning(files.count))

        let log: RunLog
        do {
            log = try RunLog(destination: destination, dryRun: dryRun)
        } catch {
            await onEvent(.status("Couldn't open the log folder: \(error.localizedDescription)"))
            return false
        }

        let started = Date()
        let seeded = await log.current()
        await onEvent(.progress(
            filename: "",
            tier: "",
            grade: 0,
            snapshot: seeded,
            total: files.count,
            elapsed: 0,
            copiedKey: nil
        ))
        var consecutiveFailures = 0
        let limit = max(1, config.maxConcurrent)

        if limit == 1 {
            for file in files {
                if pause.isPaused { break }
                let failed = await process(
                    file: file,
                    config: config,
                    model: model,
                    dryRun: dryRun,
                    destination: destination,
                    total: files.count,
                    started: started,
                    log: log,
                    onEvent: onEvent
                )
                if failed {
                    consecutiveFailures += 1
                    if consecutiveFailures >= 5 {
                        await onEvent(.status("Stopped after several unreadable photos. Leave the card plugged in and tap Start to resume."))
                        pause.pause()
                        break
                    }
                } else {
                    consecutiveFailures = 0
                }
            }
        } else {
            consecutiveFailures = await runPool(
                files: files,
                limit: limit,
                config: config,
                model: model,
                dryRun: dryRun,
                destination: destination,
                started: started,
                pause: pause,
                log: log,
                onEvent: onEvent
            )
        }

        let snap = await log.current()
        let timing = RunTiming(
            raceName: raceName,
            dryRun: dryRun,
            startedAt: started,
            finishedAt: Date(),
            scored: snap.scored,
            skipped: snap.skipped,
            copied: snap.copied,
            renamed: snap.renamed,
            copyFailures: snap.copyFailures
        )
        let summary = try? await log.writeSummary(timing: timing)
        try? await log.close()
        if let summary {
            await onEvent(.finished(summary))
        }
        return pause.isPaused
    }

    private static func runPool(
        files: [SourceFile],
        limit: Int,
        config: CullConfig,
        model: GradeModel,
        dryRun: Bool,
        destination: URL,
        started: Date,
        pause: PauseFlag,
        log: RunLog,
        onEvent: @escaping @Sendable (EngineEvent) async -> Void
    ) async -> Int {
        var consecutive = 0
        var next = 0
        await withTaskGroup(of: Bool.self) { group in
            func enqueue() {
                guard !pause.isPaused, next < files.count else { return }
                let file = files[next]
                next += 1
                group.addTask {
                    await process(
                        file: file,
                        config: config,
                        model: model,
                        dryRun: dryRun,
                        destination: destination,
                        total: files.count,
                        started: started,
                        log: log,
                        onEvent: onEvent
                    )
                }
            }
            for _ in 0..<min(limit, files.count) { enqueue() }
            while let failed = await group.next() {
                if failed { consecutive += 1 } else { consecutive = 0 }
                if consecutive >= 5 {
                    pause.pause()
                    await onEvent(.status("Stopped after several unreadable photos. Leave the card plugged in and tap Start to resume."))
                }
                if !pause.isPaused { enqueue() }
            }
        }
        return consecutive
    }

    /// Scores one JPEG and, unless this is a dry run, writes the copy. The card is never modified.
    /// Already-logged photos are skipped from filename, size, and the EXIF header. The full JPEG is read only when the photo still needs scoring.
    /// Normal files are read once into `Data`. That buffer supplies the EXIF header, the thumbnail, and the destination write, then it is released.
    private static func process(
        file: SourceFile,
        config: CullConfig,
        model: GradeModel,
        dryRun: Bool,
        destination: URL,
        total: Int,
        started: Date,
        log: RunLog,
        onEvent: @escaping @Sendable (EngineEvent) async -> Void
    ) async -> Bool {
        let byteCount: Int64
        do {
            byteCount = try ImageLoading.fileSize(of: file.url)
        } catch {
            return true
        }
        let filename = file.url.lastPathComponent
        var confirmedHeader: PhotoHeader?
        if await log.needsSkipConfirmation(filename: filename, fileSize: byteCount, dryRun: dryRun) {
            let header: PhotoHeader
            do {
                header = try ImageLoading.header(of: file.url)
            } catch {
                return true
            }
            confirmedHeader = header
            let key = PhotoKey(filename: filename, dateTimeOriginal: header.dateTimeOriginal, fileSize: header.fileSize)
            if await log.shouldSkip(key.value, dryRun: dryRun) {
                let snapshot = await log.skip()
                await onEvent(.progress(
                    filename: filename,
                    tier: "skip",
                    grade: 0,
                    snapshot: snapshot,
                    total: total,
                    elapsed: Date().timeIntervalSince(started),
                    copiedKey: nil
                ))
                return false
            }
        }
        if byteCount > ImageLoading.singleReadByteCap {
            let header: PhotoHeader
            if let confirmedHeader {
                header = confirmedHeader
            } else {
                do {
                    header = try ImageLoading.header(of: file.url)
                } catch {
                    return true
                }
            }
            return await finish(
                file: file,
                payload: .streamed,
                header: header,
                config: config,
                model: model,
                dryRun: dryRun,
                destination: destination,
                total: total,
                started: started,
                log: log,
                onEvent: onEvent
            )
        }
        let data: Data
        do {
            // `.uncached` keeps a one-shot SD read out of the file-system cache.
            data = try Data(contentsOf: file.url, options: [.uncached])
        } catch {
            return true
        }
        let header = confirmedHeader ?? ImageLoading.header(from: data, fileSize: byteCount)
        return await finish(
            file: file,
            payload: .memory(data),
            header: header,
            config: config,
            model: model,
            dryRun: dryRun,
            destination: destination,
            total: total,
            started: started,
            log: log,
            onEvent: onEvent
        )
    }

    private enum CardPayload {
        case memory(Data)
        case streamed
    }

    private static func finish(
        file: SourceFile,
        payload: CardPayload,
        header: PhotoHeader,
        config: CullConfig,
        model: GradeModel,
        dryRun: Bool,
        destination: URL,
        total: Int,
        started: Date,
        log: RunLog,
        onEvent: @escaping @Sendable (EngineEvent) async -> Void
    ) async -> Bool {
        let filename = file.url.lastPathComponent
        let key = PhotoKey(filename: filename, dateTimeOriginal: header.dateTimeOriginal, fileSize: header.fileSize)
        if await log.shouldSkip(key.value, dryRun: dryRun) {
            let snapshot = await log.skip()
            await onEvent(.progress(
                filename: filename,
                tier: "skip",
                grade: 0,
                snapshot: snapshot,
                total: total,
                elapsed: Date().timeIntervalSince(started),
                copiedKey: nil
            ))
            return false
        }

        let scored: (PhotoFeatures, CullDecision) = autoreleasepool { () -> (PhotoFeatures, CullDecision) in
            let decoded: DecodedPhoto?
            switch payload {
            case .memory(let data):
                decoded = try? ImageLoading.thumbnail(from: data, maxPixel: config.thumbnailMaxPixel)
            case .streamed:
                decoded = try? ImageLoading.thumbnail(of: file.url, maxPixel: config.thumbnailMaxPixel)
            }
            guard let decoded else {
                let decision = CullPipeline.decide(features: .unreadable, config: config, model: model)
                return (.unreadable, decision)
            }
            var visionFailed = false
            let faces: [FaceObservation]
            do {
                faces = try VisionFaceDetector.detect(in: decoded.color)
            } catch {
                faces = []
                visionFailed = true
            }
            var features = PhotoAnalyzer.analyze(image: decoded.gray, faces: faces, config: config)
            if visionFailed {
                features.notes = features.notes.isEmpty ? "vision_failed" : features.notes + "|vision_failed"
            }
            let decision = CullPipeline.decide(features: features, config: config, model: model)
            return (features, decision)
        }
        let decision = scored.1
        let name = await log.reserve(folder: decision.folder, filename: filename, dryRun: dryRun)
        var copyFailed = false
        if !dryRun {
            let folder = destination.appendingPathComponent(decision.folder, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let target = folder.appendingPathComponent(name)
                switch payload {
                case .memory(let data):
                    // Write the bytes already read. Never copyItem, and never write back to the card.
                    if FileManager.default.fileExists(atPath: target.path) {
                        throw CocoaError(.fileWriteFileExists)
                    }
                    try data.write(to: target, options: .atomic)
                case .streamed:
                    try FileManager.default.copyItem(at: file.url, to: target)
                }
            } catch {
                copyFailed = true
            }
        }
        if copyFailed {
            await onEvent(.status("Couldn't copy \(filename). It stays on the card and will be tried again."))
            return true
        }
        guard let snapshot = try? await log.record(
            file: file,
            header: header,
            key: key,
            features: scored.0,
            decision: decision,
            destinationName: name,
            dryRun: dryRun,
            copyFailed: false
        ) else { return true }
        await onEvent(.progress(
            filename: filename,
            tier: decision.tier.rawValue,
            grade: decision.grade,
            snapshot: snapshot,
            total: total,
            elapsed: Date().timeIntervalSince(started),
            copiedKey: dryRun ? nil : key.value
        ))
        return false
    }
}
