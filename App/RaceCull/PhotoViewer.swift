import ImageIO
import RaceCullCore
import SwiftUI
import UIKit

struct PhotoViewer: View {
    @ObservedObject var model: CullSessionModel
    let bucket: ReviewBucket
    @State private var index = 0
    @State private var movePicker = false
    @State private var cropping = false
    @State private var showingGrid = false
    @State private var focusedPhotoID: String?

    private var pages: [(ReviewPhoto, URL)] {
        model.reviewPages(for: bucket)
    }

    private var current: ReviewPhoto? {
        guard pages.indices.contains(index) else { return nil }
        return pages[index].0
    }

    var body: some View {
        ZStack {
            Theme.background
            if showingGrid {
                PhotoGridView(
                    pages: pages,
                    focusedIndex: index,
                    onSelect: { selected in
                        index = selected
                        focusedPhotoID = pages.indices.contains(selected) ? pages[selected].0.id : focusedPhotoID
                        showingGrid = false
                    }
                )
            } else {
                PhotoPager(urls: pages.map(\.1), index: $index)
                    .ignoresSafeArea()
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .overlay(alignment: .top) { if !cropping { header } }
        .overlay(alignment: .bottom) { if !cropping && !showingGrid { bottomBar } }
        .overlay {
            if cropping, let current, let url = pages.indices.contains(index) ? pages[index].1 : nil {
                CropRunnerView(
                    photo: current,
                    url: url,
                    onCancel: {
                        cropping = false
                    },
                    onSaved: {
                        focusedPhotoID = current.id
                    },
                    model: model
                )
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .presentationBackground(.black)
        .interactiveDismissDisabled(true)
        .onAppear {
            focusedPhotoID = current?.id
        }
        .onChange(of: pages.count) { _, count in
            guard count > 0 else { return }
            if let focusedPhotoID, let stay = pages.firstIndex(where: { $0.0.id == focusedPhotoID }) {
                index = stay
            } else if index >= count {
                index = count - 1
            }
        }
        .onChange(of: index) { _, _ in
            movePicker = false
            focusedPhotoID = current?.id
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                model.closeViewer()
            } label: {
                Text("Close")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.black.opacity(0.55))
                    .foregroundStyle(Theme.text)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")

            Button {
                movePicker = false
                showingGrid.toggle()
            } label: {
                Text(showingGrid ? "Photo" : "Grid")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.black.opacity(0.55))
                    .foregroundStyle(Theme.text)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showingGrid ? "Show photo" : "Grid")
            .disabled(pages.isEmpty)

            Spacer(minLength: 8)
                .allowsHitTesting(false)

            if let current {
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(current.gradePoints)")
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("grade")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.secondary)
                        Text(current.placeText)
                            .font(.system(size: 22, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                    }
                    Text(current.copiedFilename)
                        .font(.system(size: 17, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(ReviewCatalog.indexLabel(position: index, count: pages.count))
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondary)
                }
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.55))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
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
            if movePicker {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        choice(.t1)
                        choice(.t1Rescue)
                    }
                    HStack(spacing: 8) {
                        choice(.t2)
                        choice(.t3)
                        choice(.rejects)
                    }
                }
                .transition(.opacity)
            }
            barButton("Crop Runner", color: Theme.t1, disabled: current == nil) {
                model.viewerMessage = nil
                cropping = true
            }
            HStack(spacing: 10) {
                barButton("Keep", color: Theme.t1Rescue, disabled: bucket == .t1 || bucket == .t1Rescue) {
                    guard let current else { return }
                    send(current, to: ReviewBucket.keepDestination)
                }
                barButton("Move", color: Theme.text, disabled: current == nil) {
                    movePicker.toggle()
                }
                if bucket == .rejects {
                    deleteButton(disabled: current == nil) {
                        deleteCurrent()
                    }
                } else {
                    barButton("Reject", color: Theme.bad, disabled: false) {
                        guard let current else { return }
                        send(current, to: .rejects)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .animation(.easeInOut(duration: 0.16), value: movePicker)
    }

    private func choice(_ destination: ReviewBucket) -> some View {
        Button {
            guard let current else { return }
            send(current, to: destination)
        } label: {
            Text(destination.title)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color.black.opacity(0.72))
                .foregroundStyle(Theme.text)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(destination == bucket)
        .opacity(destination == bucket ? 0.35 : 1)
        .accessibilityLabel("Move to \(destination.title)")
    }

    private func deleteButton(disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "trash.fill")
                    .font(.system(size: 22, weight: .bold))
                Text("Delete")
            }
            .font(.system(size: 24, weight: .bold, design: .rounded))
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(Theme.destructive.opacity(disabled ? 0.45 : 1))
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel("Delete")
        .accessibilityHint("Deletes this copied photo from the iPad")
    }

    private func barButton(_ title: String, color: Color, disabled: Bool, action: @escaping () -> Void) -> some View {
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

    private func send(_ photo: ReviewPhoto, to destination: ReviewBucket) {
        let position = index
        let id = photo.id
        model.relocate(photo, to: destination)
        let updated = model.reviewByBucket[bucket] ?? []
        if updated.isEmpty {
            model.closeViewer()
            return
        }
        if let stay = updated.firstIndex(where: { $0.id == id }) {
            index = stay
        } else {
            index = min(position, updated.count - 1)
        }
        movePicker = false
    }

    private func deleteCurrent() {
        guard let current else { return }
        let position = index
        let id = current.id
        model.deleteCopiedReject(current)
        let updated = model.reviewByBucket[bucket] ?? []
        guard !updated.contains(where: { $0.id == id }) else { return }
        guard let next = ReviewCatalog.indexAfterRemoval(position: position, remainingCount: updated.count) else {
            model.closeViewer()
            return
        }
        index = next
        movePicker = false
    }
}

private struct PhotoPager: UIViewControllerRepresentable {
    var urls: [URL]
    @Binding var index: Int

    func makeUIViewController(context: Context) -> PhotoPagerController {
        let controller = PhotoPagerController()
        controller.onIndex = { newValue in
            if index != newValue { index = newValue }
        }
        controller.apply(urls: urls, index: index)
        return controller
    }

    func updateUIViewController(_ controller: PhotoPagerController, context: Context) {
        controller.onIndex = { newValue in
            if index != newValue { index = newValue }
        }
        controller.apply(urls: urls, index: index)
    }
}

private final class PhotoPagerController: UIViewController, UIScrollViewDelegate {
    let scroll = UIScrollView()
    var onIndex: ((Int) -> Void)?
    private var urls: [URL] = []
    private var index = 0
    private var pages: [Int: ZoomScrollView] = [:]
    private var pendingOffset = true
    private var lastWidth: CGFloat = 0
    private var userDragging = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        scroll.isPagingEnabled = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.backgroundColor = .black
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.delegate = self
        scroll.bounces = true
        scroll.panGestureRecognizer.maximumNumberOfTouches = 1
        view.addSubview(scroll)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if scroll.frame != view.bounds {
            scroll.frame = view.bounds
        }
        let width = scroll.bounds.width
        if width > 1, abs(width - lastWidth) > 0.5 {
            lastWidth = width
            pendingOffset = true
        }
        layoutPages()
    }

    func apply(urls: [URL], index: Int) {
        let urlsChanged = urls != self.urls
        let clamped = urls.isEmpty ? 0 : min(max(0, index), urls.count - 1)
        if urlsChanged {
            if let removed = removedIndex(from: self.urls, to: urls), !userDragging {
                adoptRemoval(at: removed, urls: urls, index: clamped)
            } else {
                self.urls = urls
                pages.values.forEach { $0.removeFromSuperview() }
                pages.removeAll()
                self.index = clamped
                pendingOffset = true
            }
        } else if clamped != self.index, !userDragging {
            self.index = clamped
            pendingOffset = true
        }
        view.setNeedsLayout()
        if scroll.bounds.width > 1 {
            layoutPages()
        }
    }

    private func removedIndex(from old: [URL], to new: [URL]) -> Int? {
        guard new.count + 1 == old.count else { return nil }
        for candidate in old.indices {
            var copy = old
            copy.remove(at: candidate)
            if copy == new { return candidate }
        }
        return nil
    }

    /// Drops one page and keeps the already-decoded neighbors, so the next photo is on screen without a blank frame.
    private func adoptRemoval(at removed: Int, urls: [URL], index: Int) {
        pages[removed]?.removeFromSuperview()
        var shifted: [Int: ZoomScrollView] = [:]
        for (key, page) in pages where key != removed {
            shifted[key > removed ? key - 1 : key] = page
        }
        pages = shifted
        self.urls = urls
        self.index = index
        pendingOffset = true
    }

    private func layoutPages() {
        let width = scroll.bounds.width
        let height = scroll.bounds.height
        guard width > 1, height > 1 else { return }
        let count = max(urls.count, 1)
        scroll.contentSize = CGSize(width: width * CGFloat(count), height: height)
        if pendingOffset {
            scroll.setContentOffset(CGPoint(x: width * CGFloat(index), y: 0), animated: false)
            pendingOffset = false
        }
        loadVisible()
    }

    private func loadVisible() {
        let width = scroll.bounds.width
        guard width > 1, !urls.isEmpty else { return }
        let current = Int(round(scroll.contentOffset.x / width))
        let needed = Set((current - 1)...(current + 1)).filter { urls.indices.contains($0) }
        for key in pages.keys where !needed.contains(key) {
            pages[key]?.removeFromSuperview()
            pages[key] = nil
        }
        for pageIndex in needed {
            let page = pages[pageIndex] ?? makePage()
            pages[pageIndex] = page
            page.frame = CGRect(x: width * CGFloat(pageIndex), y: 0, width: width, height: scroll.bounds.height)
            if page.superview == nil { scroll.addSubview(page) }
            page.display(url: urls[pageIndex])
        }
    }

    private func makePage() -> ZoomScrollView {
        let page = ZoomScrollView()
        page.onZoomed = { [weak self, weak page] zoomed in
            guard let self, let page, self.pages[self.index] === page else { return }
            self.scroll.isScrollEnabled = !zoomed
        }
        return page
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        userDragging = true
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        loadVisible()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            userDragging = false
            reportIndex()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        userDragging = false
        reportIndex()
    }

    private func reportIndex() {
        let width = scroll.bounds.width
        guard width > 1, !urls.isEmpty else { return }
        let newIndex = Int(round(scroll.contentOffset.x / width))
        guard urls.indices.contains(newIndex) else { return }
        if newIndex != index {
            pages[index]?.resetZoom()
        }
        index = newIndex
        scroll.isScrollEnabled = !(pages[newIndex]?.isZoomed ?? false)
        onIndex?(newIndex)
    }
}

private final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
    let imageView = UIImageView()
    var onZoomed: ((Bool) -> Void)?
    private(set) var isZoomed = false
    private var currentURL: URL?
    private var token = 0
    private var didRequestSharp = false
    private var isFitting = false
    private var isLayingOut = false
    private var fittedSize: CGSize = .zero
    private var fittedImageID: ObjectIdentifier?

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 5
        bouncesZoom = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .black
        isScrollEnabled = false
        isMultipleTouchEnabled = true
        panGestureRecognizer.isEnabled = false
        imageView.contentMode = .scaleAspectFit
        imageView.isAccessibilityElement = false
        addSubview(imageView)
        let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) {
        fatalError("ZoomScrollView is created in code")
    }

    func display(url: URL?) {
        guard url != currentURL else { return }
        currentURL = url
        token += 1
        didRequestSharp = false
        imageView.image = nil
        fittedSize = .zero
        fittedImageID = nil
        setZoomScale(1, animated: false)
        updatePan()
        guard let url else { return }
        let loadToken = token
        DispatchQueue.global(qos: .userInitiated).async {
            let image = PhotoImage.decode(url: url, maxPixel: 2400)
            DispatchQueue.main.async { [weak self] in
                guard let self, loadToken == self.token else { return }
                self.imageView.image = image
                self.fittedSize = .zero
                self.setNeedsLayout()
            }
        }
    }

    func resetZoom() {
        guard zoomScale > 1.01 else { return }
        setZoomScale(1, animated: false)
        updatePan()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !isLayingOut, bounds.width > 1, bounds.height > 1 else { return }
        isLayingOut = true
        defer { isLayingOut = false }
        let imageID = imageView.image.map { ObjectIdentifier($0) }
        if bounds.size != fittedSize || imageID != fittedImageID {
            let preserveZoom = zoomScale > 1.01 && bounds.size == fittedSize && imageID != fittedImageID
            if preserveZoom {
                centerImage()
            } else {
                fitImage()
            }
            fittedSize = bounds.size
            fittedImageID = imageID
        } else {
            centerImage()
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        isScrollEnabled = true
        panGestureRecognizer.isEnabled = true
        isZoomed = true
        onZoomed?(true)
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerImage()
        guard !isFitting else { return }
        updatePan()
        requestSharpIfNeeded()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        updatePan()
    }

    private func fitImage() {
        isFitting = true
        defer { isFitting = false }
        guard let image = imageView.image, image.size.width > 0, image.size.height > 0 else {
            imageView.frame = bounds
            contentSize = bounds.size
            contentInset = .zero
            return
        }
        let fit = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = CGSize(width: image.size.width * fit, height: image.size.height * fit)
        zoomScale = 1
        imageView.frame = CGRect(origin: .zero, size: size)
        contentSize = size
        contentOffset = .zero
        centerImage()
        updatePan()
    }

    private func centerImage() {
        let extraX = max(0, bounds.width - imageView.frame.width)
        let extraY = max(0, bounds.height - imageView.frame.height)
        let inset = UIEdgeInsets(top: extraY / 2, left: extraX / 2, bottom: extraY / 2, right: extraX / 2)
        if contentInset != inset { contentInset = inset }
    }

    private func updatePan() {
        let zoomed = zoomScale > 1.01
        isZoomed = zoomed
        isScrollEnabled = zoomed
        panGestureRecognizer.isEnabled = zoomed
        pinchGestureRecognizer?.isEnabled = true
        onZoomed?(zoomed)
    }

    private func requestSharpIfNeeded() {
        guard !didRequestSharp, zoomScale > 1.05, let url = currentURL else { return }
        didRequestSharp = true
        let loadToken = token
        DispatchQueue.global(qos: .userInitiated).async {
            let image = PhotoImage.decode(url: url, maxPixel: 6000)
            DispatchQueue.main.async { [weak self] in
                guard let self, loadToken == self.token, let image else { return }
                self.imageView.image = image
                self.setNeedsLayout()
            }
        }
    }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: true)
            return
        }
        guard imageView.bounds.width > 1, imageView.bounds.height > 1 else { return }
        let point = gesture.location(in: imageView)
        let scale: CGFloat = min(2.5, maximumZoomScale)
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        let origin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        zoom(to: CGRect(origin: origin, size: size), animated: true)
    }
}

private enum PhotoImage {
    static func decode(url: URL, maxPixel: Int) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(256, maxPixel),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
