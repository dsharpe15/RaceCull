import Foundation

public struct RunTiming: Equatable, Sendable {
    public var raceName: String
    public var dryRun: Bool
    public var startedAt: Date
    public var finishedAt: Date
    public var scored: Int
    public var skipped: Int
    public var copied: Int
    public var renamed: Int
    public var copyFailures: Int

    public init(
        raceName: String,
        dryRun: Bool,
        startedAt: Date,
        finishedAt: Date,
        scored: Int,
        skipped: Int,
        copied: Int,
        renamed: Int,
        copyFailures: Int
    ) {
        self.raceName = raceName
        self.dryRun = dryRun
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.scored = scored
        self.skipped = skipped
        self.copied = copied
        self.renamed = renamed
        self.copyFailures = copyFailures
    }

    public var elapsedSeconds: Double { finishedAt.timeIntervalSince(startedAt) }

    public var secondsPerPhoto: Double {
        guard scored > 0 else { return 0 }
        return elapsedSeconds / Double(scored)
    }

    public var photosPerSecond: Double {
        guard elapsedSeconds > 0 else { return 0 }
        return Double(scored) / elapsedSeconds
    }
}

public struct WaterfallCounts: Equatable, Sendable {
    public var input: Int
    public var t1: Int
    public var t2: Int
    public var t3: Int
    public var rejects: [RejectReason: Int]
    public var exposureUnder: Int
    public var exposureOver: Int
    public var exposureBoth: Int
    public var dryRunOnly: Int

    public var leftAfterT1: Int { input - t1 }
    public var leftAfterT2: Int { leftAfterT1 - t2 }
    public var leftAfterT3: Int { leftAfterT2 - t3 }
    public var rejectTotal: Int { rejects.values.reduce(0, +) }

    public static func tally(_ entries: [ManifestEntry]) -> WaterfallCounts {
        var counts = WaterfallCounts(
            input: entries.count,
            t1: 0,
            t2: 0,
            t3: 0,
            rejects: Dictionary(uniqueKeysWithValues: RejectReason.allCases.map { ($0, 0) }),
            exposureUnder: 0,
            exposureOver: 0,
            exposureBoth: 0,
            dryRunOnly: entries.filter(\.dryRun).count
        )
        for entry in entries {
            switch entry.tier {
            case Tier.t1.rawValue: counts.t1 += 1
            case Tier.t1Rescue.rawValue:
                // Review-only Wave 2 keepers. Auto-cull never writes this tier.
                break
            case Tier.t2.rawValue: counts.t2 += 1
            case Tier.t3.rawValue: counts.t3 += 1
            default:
                let reason = RejectReason(rawValue: entry.primaryReason) ?? .blur
                counts.rejects[reason, default: 0] += 1
                if reason == .exposure {
                    switch entry.exposureDirection {
                    case ExposureDirection.under.rawValue: counts.exposureUnder += 1
                    case ExposureDirection.over.rawValue: counts.exposureOver += 1
                    case ExposureDirection.both.rawValue: counts.exposureBoth += 1
                    default: break
                    }
                }
            }
        }
        return counts
    }
}

public enum SummaryLog {
    public static func render(entries: [ManifestEntry], timing: RunTiming) -> String {
        let counts = WaterfallCounts.tally(entries)
        let started = iso(timing.startedAt)
        let finished = iso(timing.finishedAt)
        var lines: [String] = []
        lines.append("CullMaster summary")
        lines.append("Race: \(timing.raceName.isEmpty ? "(unnamed)" : timing.raceName)")
        lines.append("Dry run: \(timing.dryRun ? "yes — nothing was copied" : "no")")
        lines.append("Started: \(started)")
        lines.append("Finished: \(finished)")
        lines.append("")
        lines.append("This run")
        lines.append("  Scored: \(timing.scored)")
        lines.append("  Skipped (already logged): \(timing.skipped)")
        lines.append("  Copied: \(timing.copied)")
        lines.append("  Renamed on collision: \(timing.renamed)")
        lines.append("  Copy failures: \(timing.copyFailures)")
        lines.append(String(format: "  Elapsed: %.1f s (%@)", timing.elapsedSeconds, formatDuration(timing.elapsedSeconds)))
        lines.append(String(format: "  Seconds per photo: %.2f", timing.secondsPerPhoto))
        lines.append(String(format: "  Photos per second: %.2f", timing.photosPerSecond))
        lines.append("")
        lines.append("Waterfall (every photo in the manifest)")
        lines.append("  \(counts.input) in")
        lines.append("  \(counts.t1) T1    \(counts.leftAfterT1) left")
        lines.append("  \(counts.t2) T2    \(counts.leftAfterT2) left")
        lines.append("  \(counts.t3) T3    \(counts.leftAfterT3) left")
        lines.append("  \(counts.rejectTotal) rejects")
        lines.append("")
        lines.append("Rejects by reason")
        for reason in [RejectReason.blur, .exposure, .focusMiss, .empty, .nearMiss, .manual] {
            lines.append("  \(reason.folderName): \(counts.rejects[reason] ?? 0)")
            if reason == .exposure {
                lines.append("    under: \(counts.exposureUnder)")
                lines.append("    over: \(counts.exposureOver)")
                lines.append("    both: \(counts.exposureBoth)")
            }
        }
        lines.append("")
        lines.append("Manifest photos: \(counts.input)")
        lines.append("Dry-run only: \(counts.dryRunOnly)")
        lines.append("Nothing on the card was deleted or modified.")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    public static func formatDuration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "n/a" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        return String(format: "%d:%02d", minutes, secs)
    }

    private static func iso(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}
