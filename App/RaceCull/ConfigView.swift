import RaceCullCore
import SwiftUI

struct ConfigView: View {
    @StateObject private var editor = ConfigEditor()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("These thresholds decide the tier folders. They are saved as racecull-config.json in the CullMaster folder in Files. A copy of that file inside a run folder overrides this one for that run.")
                    .font(.system(size: 20, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !editor.message.isEmpty {
                    Text(editor.message)
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .foregroundStyle(editor.messageIsError ? Theme.bad : Theme.t1)
                }

                ForEach(ConfigEditor.sections, id: \.title) { section in
                    Text(section.title)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .padding(.top, 8)
                    ForEach(section.fields, id: \.key) { field in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(field.title)
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                            Text(field.help)
                                .font(.system(size: 16, weight: .regular, design: .rounded))
                                .foregroundStyle(Theme.secondary)
                            TextField(field.key, text: binding(field.key))
                                .textFieldStyle(.plain)
                                .font(.system(size: 24, weight: .semibold, design: .monospaced))
                                .keyboardType(.decimalPad)
                                .padding(12)
                                .background(Theme.card)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }

                BigButton(title: "Save thresholds") { editor.save() }
                Button("Reset to built-in defaults") { editor.reset() }
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.t2)
            }
            .padding(24)
        }
        .onAppear { editor.load() }
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(
            get: { editor.values[key] ?? "" },
            set: { editor.values[key] = $0 }
        )
    }
}

@MainActor
final class ConfigEditor: ObservableObject {
    struct Field {
        var key: String
        var title: String
        var help: String
        var integer: Bool
    }

    struct Section {
        var title: String
        var fields: [Field]
    }

    static let sections: [Section] = [
        Section(title: "Run", fields: [
            Field(key: "thumbnailMaxPixel", title: "Thumbnail long edge", help: "Decoded size in pixels. 1800 keeps the full 24 megapixel file off the CPU.", integer: true),
            Field(key: "maxConcurrent", title: "Photos at once", help: "3 overlaps the USB read with scoring. Lower it if the iPad gets hot.", integer: true),
            Field(key: "gridColumns", title: "Sharpness columns", help: "Grid used for the Laplacian tiles.", integer: true),
            Field(key: "gridRows", title: "Sharpness rows", help: "Grid used for the Laplacian tiles.", integer: true)
        ]),
        Section(title: "Face", fields: [
            Field(key: "usableFaceMinArea", title: "Smallest usable face", help: "Fraction of the frame. Below this, a face is too small for T1 and T2. A sharp one can still make T3.", integer: false),
            Field(key: "t1MinFaceArea", title: "T1 minimum face size", help: "Fraction of the frame. T1 needs a face this large.", integer: false),
            Field(key: "t1MinFaceSharpness", title: "T1 face sharpness", help: "0 to 1. Vision capture quality, or face-crop sharpness when quality is missing.", integer: false),
            Field(key: "t1MinFaceExposure", title: "T1 face exposure", help: "0 to 1. How close the face brightness is to a usable midtone.", integer: false),
            Field(key: "t1MaxYawDegrees", title: "T1 max yaw", help: "Degrees off the camera. Past this, a sharp face is T2.", integer: false),
            Field(key: "t1MaxRollDegrees", title: "T1 max roll", help: "Degrees of head tilt.", integer: false),
            Field(key: "t2MinFaceSharpness", title: "T2 face sharpness", help: "A usable face that misses T1 still needs to be this sharp, looking at the camera or not.", integer: false),
            Field(key: "t2MinFaceArea", title: "T2 minimum face size", help: "Fraction of the frame.", integer: false),
            Field(key: "t2MinFaceExposure", title: "T2 face exposure", help: "0 to 1.", integer: false),
            Field(key: "eyeMinAspect", title: "Open-eye aspect", help: "Eye height divided by width. Below this counts as closed, down, or sunglasses.", integer: false),
            Field(key: "edgeMargin", title: "Edge margin", help: "A face this close to the frame edge is edge-cut and is not T1, T2, or T3.", integer: false)
        ]),
        Section(title: "Sharpness and exposure", fields: [
            Field(key: "t3MinSharpestTile", title: "T3 minimum sharpness", help: "Laplacian variance of the sharpest tile. This is the main blur gate. Read sharpest_tile in the CSV and set this from real photos.", integer: false),
            Field(key: "t3MinFaceSharpness", title: "T3 face sharpness", help: "0 to 1. A visible face softer than this is blur, even when a sign or curb behind the runner is sharp.", integer: false),
            Field(key: "sharpSaturation", title: "Sharpness score ceiling", help: "Variance that counts as 1.0 in the grade. Does not change tiers.", integer: false),
            Field(key: "t3MinSubjectBackgroundRatio", title: "Subject / background", help: "Below this, with a sharp background, the photo is a focus miss.", integer: false),
            Field(key: "focusMissMinBackground", title: "Focus-miss background", help: "Background variance below this is just blur, not focus on the crowd.", integer: false),
            Field(key: "t3MinBrightness", title: "Minimum brightness", help: "Mean frame brightness, 0 to 1. Below this is underexposed.", integer: false),
            Field(key: "t3MaxBrightness", title: "Maximum brightness", help: "Above this is overexposed.", integer: false),
            Field(key: "t3MaxHighlightClip", title: "Highlight clip", help: "Fraction of pixels blown out.", integer: false),
            Field(key: "t3MaxShadowClip", title: "Shadow clip", help: "Fraction of pixels crushed black.", integer: false),
            Field(key: "t3MaxMisfire", title: "Empty / misfire", help: "0 to 1. Above this, a flat or black frame is Empty.", integer: false),
            Field(key: "nearMissMinCloseness", title: "Near-miss closeness", help: "0 to 100. A reject this close to T3 goes in Rejects/NearMiss.", integer: false)
        ])
    ]

    @Published var values: [String: String] = [:]
    @Published var message = ""
    @Published var messageIsError = false

    func load() {
        fill(ConfigStore.loadAppConfig())
        message = ""
    }

    func save() {
        do {
            let config = try parsed()
            try ConfigStore.saveAppConfig(config)
            fill(config)
            message = "Saved. The next run uses these thresholds unless the run folder has its own racecull-config.json."
            messageIsError = false
        } catch {
            message = error.localizedDescription
            messageIsError = true
        }
    }

    func reset() {
        do {
            try ConfigStore.saveAppConfig(.default)
            fill(.default)
            message = "Reset to the built-in defaults and saved."
            messageIsError = false
        } catch {
            message = error.localizedDescription
            messageIsError = true
        }
    }

    private func fill(_ config: CullConfig) {
        guard let data = try? CullConfig.prettyJSON(config),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        var next: [String: String] = [:]
        for section in Self.sections {
            for field in section.fields {
                if let value = object[field.key] {
                    next[field.key] = String(describing: value)
                }
            }
        }
        values = next
    }

    private func parsed() throws -> CullConfig {
        let data = try CullConfig.prettyJSON(ConfigStore.loadAppConfig())
        var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        for section in Self.sections {
            for field in section.fields {
                let raw = (values[field.key] ?? "").trimmingCharacters(in: .whitespaces)
                if field.integer {
                    guard let number = Int(raw) else {
                        throw ConfigEditError.badNumber(field.title)
                    }
                    object[field.key] = number
                } else {
                    guard let number = Double(raw) else {
                        throw ConfigEditError.badNumber(field.title)
                    }
                    object[field.key] = number
                }
            }
        }
        let merged = try JSONSerialization.data(withJSONObject: object)
        return try CullConfig.load(from: merged)
    }
}

enum ConfigEditError: LocalizedError {
    case badNumber(String)
    var errorDescription: String? {
        switch self {
        case .badNumber(let title): return "\(title) needs a number."
        }
    }
}
