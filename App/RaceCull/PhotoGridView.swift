import Dispatch
import ImageIO
import RaceCullCore
import SwiftUI
import UIKit

/// Medium-thumbnail grid for scanning a review bucket. Tapping a cell returns to that photo full screen.
struct PhotoGridView: View {
    let pages: [(ReviewPhoto, URL)]
    let focusedIndex: Int
    var onSelect: (Int) -> Void

    var body: some View {
        GeometryReader { geo in
            let columns = Self.columnCount(for: geo.size)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(Array(pages.enumerated()), id: \.element.0.id) { index, page in
                            Button {
                                onSelect(index)
                            } label: {
                                PhotoGridCell(
                                    url: page.1,
                                    filename: page.0.copiedFilename,
                                    focused: index == focusedIndex
                                )
                            }
                            .buttonStyle(.plain)
                            .id(page.0.id)
                            .accessibilityLabel(index == focusedIndex ? "Current photo, \(page.0.copiedFilename)" : page.0.copiedFilename)
                            .accessibilityHint("Shows this photo full screen")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 88)
                    .padding(.bottom, 24)
                }
                .background(Theme.background)
                .onAppear {
                    scrollToFocused(proxy: proxy)
                }
                .onChange(of: focusedIndex) { _, _ in
                    scrollToFocused(proxy: proxy)
                }
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .onDisappear {
            GridThumbnailStore.cancelOutstanding()
        }
    }

    private func scrollToFocused(proxy: ScrollViewProxy) {
        guard pages.indices.contains(focusedIndex) else { return }
        let id = pages[focusedIndex].0.id
        DispatchQueue.main.async {
            proxy.scrollTo(id, anchor: .center)
        }
    }

    /// Landscape iPads show 3–4 medium thumbnails across. Portrait uses fewer, adaptive columns.
    static func columnCount(for size: CGSize) -> [GridItem] {
        let landscape = size.width > size.height
        let count: Int
        if landscape {
            count = size.width >= 1100 ? 4 : 3
        } else if size.width >= 700 {
            count = 3
        } else {
            count = 2
        }
        return Array(repeating: GridItem(.flexible(), spacing: 10), count: count)
    }
}

private struct PhotoGridCell: View {
    let url: URL
    let filename: String
    let focused: Bool
    @State private var image: UIImage?
    @State private var loadID = UUID()

    var body: some View {
        ZStack {
            Theme.card
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ProgressView()
                    .tint(Theme.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(2 / 3, contentMode: .fit)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(focused ? Theme.t1 : Color.white.opacity(0.08), lineWidth: focused ? 3 : 1)
        )
        .overlay(alignment: .bottom) {
            Text(filename)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.55))
        }
        .task(id: url) {
            await load()
        }
        .onDisappear {
            loadID = UUID()
        }
    }

    private func load() async {
        let token = loadID
        if let cached = GridThumbnailStore.cached(url: url) {
            image = cached
            return
        }
        let target = url
        let decoded = await Task.detached(priority: .userInitiated) {
            GridThumbnailStore.decode(url: target)
        }.value
        guard !Task.isCancelled, token == loadID else { return }
        if let decoded {
            GridThumbnailStore.store(decoded, for: url)
            image = decoded
        }
    }
}

enum GridThumbnailStore {
    /// Medium grid cells on a landscape iPad. Large enough to judge a runner, small enough to cache hundreds.
    static let maxPixel = 512
    /// Embedded EXIF thumbs smaller than this look soft in the grid, so those files are downsampled from the JPEG instead.
    static let embeddedMinLongEdge = 320
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 480
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()
    private static let generation = Generation()
    /// Caps in-flight JPEG work so a fast flick through 1,300 photos does not decode dozens of frames at once.
    private static let decodeSlots = DispatchSemaphore(value: 3)

    static func cached(url: URL) -> UIImage? {
        cache.object(forKey: url.path as NSString)
    }

    static func store(_ image: UIImage, for url: URL) {
        let pixels = pixelCount(image)
        cache.setObject(image, forKey: url.path as NSString, cost: max(pixels * 4, 1))
    }

    static func cancelOutstanding() {
        generation.bump()
    }

    static func decode(url: URL) -> UIImage? {
        let stamp = generation.current
        decodeSlots.wait()
        defer { decodeSlots.signal() }
        guard stamp == generation.current else { return nil }
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        guard stamp == generation.current else { return nil }

        if let embedded = embeddedThumbnail(from: source), max(embedded.width, embedded.height) >= embeddedMinLongEdge {
            guard stamp == generation.current else { return nil }
            return UIImage(cgImage: fitted(embedded, maxPixel: maxPixel))
        }

        // No usable embedded preview (common for CullMaster crops). Downsample the JPEG off the full bitmap path.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard stamp == generation.current else { return nil }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        guard stamp == generation.current else { return nil }
        return UIImage(cgImage: image)
    }

    /// Reads the camera's embedded preview when ImageIO has one. Does not decode the full 24 MP frame.
    private static func embeddedThumbnail(from source: CGImageSource) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func fitted(_ image: CGImage, maxPixel: Int) -> CGImage {
        let longEdge = max(image.width, image.height)
        guard longEdge > maxPixel, longEdge > 0 else { return image }
        let scale = CGFloat(maxPixel) / CGFloat(longEdge)
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    private static func pixelCount(_ image: UIImage) -> Int {
        if let cgImage = image.cgImage {
            return cgImage.width * cgImage.height
        }
        return Int(image.size.width * image.size.height * image.scale * image.scale)
    }

    private final class Generation: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        var current: Int {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func bump() {
            lock.lock()
            value += 1
            lock.unlock()
        }
    }
}
