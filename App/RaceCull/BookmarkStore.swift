import Foundation
import RaceCullCore

enum BookmarkKey {
    static let source = "racecull.bookmark.source"
    static let destination = "racecull.bookmark.destination"
    static let keepers = "racecull.bookmark.keepers"
    static let rejects = "racecull.bookmark.rejects"
    static let raceName = "racecull.raceName"
    static let dryRun = "racecull.dryRun"
    static let useDefaultDestination = "racecull.useDefaultDestination"
}

enum BookmarkStore {
    static func save(_ url: URL, key: String) throws {
        let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: key)
    }

    static func resolve(_ key: String) -> URL? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return nil
        }
        if stale {
            try? save(url, key: key)
        }
        return url
    }

    static func clear(_ key: String) {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

enum ConfigStore {
    static func documentsURL() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var appConfigURL: URL {
        documentsURL().appendingPathComponent(DestinationLayout.configFileName)
    }

    static var appModelURL: URL {
        documentsURL().appendingPathComponent(DestinationLayout.modelFileName)
    }

    static func defaultRunFolder(raceName: String) -> URL {
        let name = DestinationLayout.sanitizeRaceName(raceName)
        return documentsURL()
            .appendingPathComponent("RaceCull", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }

    static func loadAppConfig() -> CullConfig {
        guard let data = try? Data(contentsOf: appConfigURL),
              let config = try? CullConfig.load(from: data) else {
            return .default
        }
        return config
    }

    static func saveAppConfig(_ config: CullConfig) throws {
        let data = try CullConfig.prettyJSON(config)
        try data.write(to: appConfigURL, options: .atomic)
    }

    /// A config inside the run folder wins. Otherwise the Documents file, otherwise built-in defaults.
    static func loadForRun(destination: URL) -> CullConfig {
        let runFile = destination.appendingPathComponent(DestinationLayout.configFileName)
        if let data = try? Data(contentsOf: runFile), let config = try? CullConfig.load(from: data) {
            return config
        }
        return loadAppConfig()
    }

    static func loadModel(destination: URL?) -> GradeModel {
        if let destination {
            let runFile = destination.appendingPathComponent(DestinationLayout.modelFileName)
            if let data = try? Data(contentsOf: runFile), let model = try? GradeModel.load(from: data) {
                return model
            }
        }
        if let data = try? Data(contentsOf: appModelURL), let model = try? GradeModel.load(from: data) {
            return model
        }
        return .builtIn
    }

    static func saveModel(_ model: GradeModel) throws {
        let data = try model.prettyJSON()
        try data.write(to: appModelURL, options: .atomic)
    }

    static func modelNote(_ model: GradeModel) -> String {
        if model.isTrained {
            let accuracy = model.holdoutAccuracy.map { String(format: "%.0f%% holdout", $0 * 100) } ?? "trained"
            return "Grade: trained weights (\(accuracy)). Tiers still use thresholds."
        }
        return "Grade: built-in weights. Tiers use thresholds."
    }
}
