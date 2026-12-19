import SwiftUI
import UIKit

enum AppSection: String, CaseIterable, Identifiable {
    case run = "Run"
    case train = "Train"
    case thresholds = "Thresholds"
    var id: String { rawValue }
}

struct RootView: View {
    @StateObject private var session = CullSessionModel()
    @StateObject private var training = TrainModel()
    @State private var section: AppSection = .run
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("CullMaster")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.text)
                HStack(spacing: 8) {
                    ForEach(AppSection.allCases) { item in
                        Button {
                            section = item
                        } label: {
                            Text(item.rawValue)
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(section == item ? Color.white : Theme.card)
                                .foregroundStyle(section == item ? Color.black : Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 8)

            ZStack {
                RunView(model: session)
                    .opacity(section == .run ? 1 : 0)
                    .allowsHitTesting(section == .run)
                    .accessibilityHidden(section != .run)
                TrainView(model: training)
                    .opacity(section == .train ? 1 : 0)
                    .allowsHitTesting(section == .train)
                    .accessibilityHidden(section != .train)
                ConfigView()
                    .opacity(section == .thresholds ? 1 : 0)
                    .allowsHitTesting(section == .thresholds)
                    .accessibilityHidden(section != .thresholds)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear { applyIdleTimer() }
        .onChange(of: session.phase) { _, _ in applyIdleTimer() }
        .onChange(of: training.phase) { _, _ in applyIdleTimer() }
        .onChange(of: scenePhase) { _, phase in
            session.sceneChanged(phase)
            applyIdleTimer()
        }
    }

    private func applyIdleTimer() {
        let awake = session.keepsScreenAwake || training.keepsScreenAwake
        UIApplication.shared.isIdleTimerDisabled = awake
    }
}
