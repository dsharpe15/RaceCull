import RaceCullCore
import SwiftUI
import UniformTypeIdentifiers

struct RunView: View {
    @ObservedObject var model: CullSessionModel
    @State private var pickingSource = false
    @State private var pickingDestination = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(model.modelNote)
                    .font(.system(size: 18, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondary)

                folderRow(title: "Card folder", value: model.sourceLabel, button: "Pick card") {
                    pickingSource = true
                }
                VStack(alignment: .leading, spacing: 8) {
                    folderRow(title: "Copy into", value: model.destinationLabel, button: "Pick folder") {
                        pickingDestination = true
                    }
                    Button("Use the CullMaster folder in Files") {
                        model.useAppFolder()
                    }
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.t3)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Race name")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                    TextField("Philadelphia or leave blank for today’s date", text: $model.raceName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .padding(16)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .onChange(of: model.raceName) { _, _ in model.rememberSettings() }
                }

                Toggle(isOn: $model.dryRun) {
                    Text("Dry run — score and log, don’t copy")
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                }
                .tint(Theme.t2)
                .onChange(of: model.dryRun) { _, _ in model.rememberSettings() }

                Text("\(model.processed + model.skipped) of \(model.total)")
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text)
                ProgressView(value: progressValue)
                    .tint(.white)
                Text(model.currentFile.isEmpty ? " " : model.currentFile)
                    .font(.system(size: 20, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    CountTile(title: "T1", value: model.t1, color: Theme.t1, action: reviewAction(.t1))
                    CountTile(title: "T2", value: model.t2, color: Theme.t2, action: reviewAction(.t2))
                    CountTile(title: "T3", value: model.t3, color: Theme.t3, action: reviewAction(.t3))
                    CountTile(title: "Rejects", value: model.rejects, color: Theme.bad, action: reviewAction(.rejects))
                }

                HStack {
                    stat("Elapsed", SummaryLog.formatDuration(model.elapsed))
                    stat("Left", model.eta.map(SummaryLog.formatDuration) ?? "—")
                    stat("Per sec", String(format: "%.2f", model.photosPerSecond))
                }
                if model.skipped > 0 || model.copyFailures > 0 {
                    Text("Skipped \(model.skipped) already logged. Copy failures \(model.copyFailures). Copied \(model.copied).")
                        .font(.system(size: 18, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                }

                Text(model.status)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)

                if let error = model.errorText {
                    Text(error)
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.bad)
                }

                BigButton(title: model.startTitle) {
                    model.toggleRun()
                }
                .disabled(!model.canStart)
                .opacity(model.canStart ? 1 : 0.45)
                .accessibilityLabel(model.startTitle)

                if model.canOpenInFiles {
                    BigButton(title: "Open in Files", filled: false) {
                        model.openInFiles()
                    }
                    .accessibilityHint("Opens this run folder in the Files app")
                }

                if !model.summary.isEmpty {
                    Text(model.summary)
                        .font(.system(size: 16, weight: .regular, design: .monospaced))
                        .foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .padding(24)
        }
        .fileImporter(isPresented: $pickingSource, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                model.didPickSource(url)
            }
        }
        .fileImporter(isPresented: $pickingDestination, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                model.didPickDestination(url)
            }
        }
        .fullScreenCover(item: $model.activeBucket) { bucket in
            PhotoViewer(model: model, bucket: bucket)
        }
    }

    private func reviewAction(_ bucket: ReviewBucket) -> (() -> Void)? {
        guard model.canReview(bucket) else { return nil }
        return { model.openViewer(bucket) }
    }

    private var progressValue: Double {
        guard model.total > 0 else { return 0 }
        return Double(model.processed + model.skipped) / Double(model.total)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.secondary)
            Text(value)
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func folderRow(title: String, value: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.secondary)
                Text(value)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button(button, action: action)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.white)
                .foregroundStyle(.black)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
