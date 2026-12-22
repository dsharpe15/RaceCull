import RaceCullCore
import SwiftUI
import UIKit

struct CropRunnerView: View {
    let photo: ReviewPhoto
    let url: URL
    var onCancel: () -> Void
    var onSaved: () -> Void

    @ObservedObject var model: CullSessionModel

    @State private var image: UIImage?
    @State private var faces: [FaceObservation] = []
    @State private var pixelSize = PixelSize(width: 0, height: 0)
    @State private var phase: Phase = .looking
    @State private var selectedFace: Int?
    @State private var croppedFaces: Set<Int> = []
    @State private var crop = NormRect(x: 0, y: 0, width: 0, height: 0)
    @State private var warning: String?
    @State private var dragStart: NormRect?
    @State private var saving = false

    private enum Phase {
        case looking
        case pickFace
        case preview
        case noFace
        case failed
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image {
                GeometryReader { geo in
                    let fitted = fittedRect(imageSize: image.size, in: geo.size)
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                    overlay(fitted: fitted)
                }
            } else if phase == .looking {
                ProgressView()
                    .tint(.white)
            }
            VStack {
                header
                Spacer()
                footer
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .task { await load() }
    }

    private var savedAtLeastOneCrop: Bool { !croppedFaces.isEmpty }

    private var exitButtonTitle: String { savedAtLeastOneCrop ? "Done" : "Cancel" }

    private var header: some View {
        HStack {
            Button(exitButtonTitle, action: onCancel)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.55))
                .foregroundStyle(Theme.text)
                .clipShape(Capsule())
                .accessibilityLabel(exitButtonTitle)
            Spacer()
            Text(headerTitle)
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.55))
                .clipShape(Capsule())
        }
    }

    private var headerTitle: String {
        switch phase {
        case .looking: return "Looking for runners…"
        case .pickFace: return "Tap a runner"
        case .preview: return "Drag to nudge the crop"
        case .noFace: return RunnerCrop.noFaceMessage
        case .failed: return "Couldn't open that photo"
        }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            if let warning {
                Text(warning)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.t2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.72))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if let message = model.viewerMessage {
                Text(message)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(model.viewerMessageIsError ? Theme.bad : Theme.t1Rescue)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.72))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            HStack(spacing: 10) {
                if phase == .preview {
                    cropBarButton("Save Crop", color: Theme.t1Rescue, disabled: saving) {
                        save()
                    }
                }
                cropBarButton(phase == .preview && faces.count > 1 ? "Done" : exitButtonTitle, color: Theme.text, disabled: saving) {
                    if phase == .preview && faces.count > 1 {
                        phase = .pickFace
                        warning = nil
                    } else {
                        onCancel()
                    }
                }
            }
        }
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func overlay(fitted: CGRect) -> some View {
        if phase == .pickFace {
            ForEach(faces.indices, id: \.self) { index in
                let box = displayRect(faces[index].boundingBox, in: fitted)
                Button {
                    choose(index)
                } label: {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(croppedFaces.contains(index) ? Theme.t2 : Color.green, lineWidth: 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.green.opacity(croppedFaces.contains(index) ? 0.08 : 0.12))
                        )
                }
                .buttonStyle(.plain)
                .frame(width: box.width, height: box.height)
                .position(x: box.midX, y: box.midY)
                .accessibilityLabel(croppedFaces.contains(index) ? "Runner already cropped" : "Crop this runner")
            }
        }
        if phase == .preview {
            let box = displayRect(crop, in: fitted)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(Color.white, lineWidth: 2)
                .background(Color.white.opacity(0.06))
                .frame(width: box.width, height: box.height)
                .position(x: box.midX, y: box.midY)
                .gesture(dragGesture(fitted: fitted))
            Circle()
                .fill(Color.white)
                .frame(width: 28, height: 28)
                .position(x: box.maxX, y: box.maxY)
                .gesture(resizeGesture(fitted: fitted))
                .accessibilityLabel("Resize crop")
        }
    }

    private func cropBarButton(_ title: String, color: Color, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: 68)
                .background(Color.black.opacity(0.55))
                .foregroundStyle(color)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(color.opacity(disabled ? 0.25 : 0.95), lineWidth: 1.5)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }

    private func load() async {
        phase = .looking
        let target = url
        do {
            let detected = try await Task.detached(priority: .userInitiated) {
                try CropJPEG.detectFaces(url: target)
            }.value
            image = UIImage(cgImage: detected.image)
            faces = detected.faces
            pixelSize = detected.size
            if detected.faces.isEmpty {
                phase = .noFace
            } else if detected.faces.count == 1 {
                choose(0)
            } else {
                phase = .pickFace
            }
        } catch {
            phase = .failed
        }
    }

    private func choose(_ index: Int) {
        guard faces.indices.contains(index) else { return }
        selectedFace = index
        crop = RunnerCrop.frame(face: faces[index].boundingBox, image: pixelSize)
        refreshWarning()
        phase = .preview
        model.viewerMessage = nil
    }

    private func refreshWarning() {
        warning = RunnerCrop.warning(for: RunnerCrop.outputSize(crop: crop, image: pixelSize))
    }

    private func dragGesture(fitted: CGRect) -> some Gesture {
        DragGesture()
            .onChanged { value in
                if dragStart == nil { dragStart = crop }
                guard let start = dragStart, fitted.width > 1, fitted.height > 1 else { return }
                let dx = Double(value.translation.width / fitted.width)
                // View y grows downward; Vision y grows upward.
                let dy = Double(-value.translation.height / fitted.height)
                crop = RunnerCrop.nudged(start, dx: dx, dy: dy)
                refreshWarning()
            }
            .onEnded { _ in
                dragStart = nil
            }
    }

    private func resizeGesture(fitted: CGRect) -> some Gesture {
        DragGesture()
            .onChanged { value in
                if dragStart == nil { dragStart = crop }
                guard let start = dragStart, fitted.width > 1 else { return }
                let delta = Double((value.translation.width + value.translation.height) / (2 * fitted.width))
                crop = RunnerCrop.resized(start, scale: 1 + delta * 2, image: pixelSize)
                refreshWarning()
            }
            .onEnded { _ in
                dragStart = nil
            }
    }

    private func save() {
        guard !saving, let cgImage = image?.cgImage else { return }
        saving = true
        let cropBox = crop
        let source = url
        let current = photo
        let faceIndex = selectedFace
        Task {
            let data = await Task.detached(priority: .userInitiated) {
                CropJPEG.jpegData(image: cgImage, crop: cropBox, sourceURL: source)
            }.value
            saving = false
            guard let data else {
                model.viewerMessage = "Couldn't save that crop. The card was not changed."
                model.viewerMessageIsError = true
                return
            }
            if await model.saveCrop(photo: current, jpegData: data) {
                if let faceIndex {
                    croppedFaces.insert(faceIndex)
                }
                onSaved()
                if faces.count > 1 {
                    phase = .pickFace
                } else {
                    onCancel()
                }
            }
        }
    }

    private func fittedRect(imageSize: CGSize, in bounds: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, bounds.width > 0, bounds.height > 0 else {
            return CGRect(origin: .zero, size: bounds)
        }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    /// Vision box (origin bottom-left) into the fitted image rect (origin top-left).
    private func displayRect(_ box: NormRect, in fitted: CGRect) -> CGRect {
        CGRect(
            x: fitted.minX + CGFloat(box.x) * fitted.width,
            y: fitted.minY + CGFloat(1 - box.maxY) * fitted.height,
            width: CGFloat(box.width) * fitted.width,
            height: CGFloat(box.height) * fitted.height
        )
    }
}
