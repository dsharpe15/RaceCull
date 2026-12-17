import SwiftUI
import UniformTypeIdentifiers

struct TrainView: View {
    @ObservedObject var model: TrainModel
    @State private var pickingKeepers = false
    @State private var pickingRejects = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Train the grade on photos you already sorted. Pick a folder of keepers and a folder of rejects, like the Philadelphia sets. This does not change tier thresholds.")
                    .font(.system(size: 22, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                pickRow("Keepers", model.keepersLabel) { pickingKeepers = true }
                pickRow("Rejects", model.rejectsLabel) { pickingRejects = true }

                if !model.progress.isEmpty {
                    Text(model.progress)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                if let error = model.errorText {
                    Text(error)
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.bad)
                }
                if !model.report.isEmpty {
                    Text(model.report)
                        .font(.system(size: 20, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }

                BigButton(title: model.phase == .running ? "Training…" : "Train") {
                    model.train()
                }
                .disabled(model.phase == .running)
                .opacity(model.phase == .running ? 0.45 : 1)

                Button("Reset to built-in weights") {
                    model.resetWeights()
                }
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.t2)
            }
            .padding(24)
        }
        .fileImporter(isPresented: $pickingKeepers, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { model.didPickKeepers(url) }
        }
        .fileImporter(isPresented: $pickingRejects, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { model.didPickRejects(url) }
        }
    }

    private func pickRow(_ title: String, _ value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                    Text(value)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.text)
                }
                Spacer()
                Text("Pick")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(16)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
