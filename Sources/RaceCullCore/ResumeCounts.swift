import Foundation

/// Tile counts to show when a run starts or resumes.
/// Real runs follow the copies still in the folders. Dry runs follow the dry-run log, because nothing was copied.
public enum ResumeCounts {
    public static func seed(runFolder: URL, dryRun: Bool, fileManager: FileManager = .default) -> TierCounts {
        let manifestURL = RunFolderPaths.manifestURL(runFolder: runFolder)
        let store = (try? ManifestStore.load(from: manifestURL)) ?? ManifestStore()
        return seed(runFolder: runFolder, manifest: store, dryRun: dryRun, fileManager: fileManager)
    }

    public static func seed(
        runFolder: URL,
        manifest: ManifestStore,
        dryRun: Bool,
        fileManager: FileManager = .default
    ) -> TierCounts {
        if dryRun {
            return dryRunCounts(entries: manifest.entries)
        }
        return CullRestore.load(runFolder: runFolder, fileManager: fileManager).counts
    }

    /// Dry-run rows only. A later real copy of the same photo replaces the dry-run row and is left out.
    public static func dryRunCounts(entries: [ManifestEntry]) -> TierCounts {
        var counts = TierCounts()
        for entry in entries where entry.dryRun {
            switch entry.tier {
            case Tier.t1.rawValue:
                counts.t1 += 1
            case Tier.t1Rescue.rawValue:
                counts.t1Rescue += 1
            case Tier.t2.rawValue:
                counts.t2 += 1
            case Tier.t3.rawValue:
                counts.t3 += 1
            case Tier.reject.rawValue:
                counts.rejects += 1
            default:
                break
            }
        }
        return counts
    }

    /// Live tile counts after one more scored photo. T1Rescue stays put: auto-cull never writes that folder.
    public static func adding(_ decisionTier: String, to counts: TierCounts) -> TierCounts {
        var next = counts
        switch decisionTier {
        case Tier.t1.rawValue:
            next.t1 += 1
        case Tier.t2.rawValue:
            next.t2 += 1
        case Tier.t3.rawValue:
            next.t3 += 1
        case Tier.reject.rawValue:
            next.rejects += 1
        default:
            break
        }
        return next
    }
}
