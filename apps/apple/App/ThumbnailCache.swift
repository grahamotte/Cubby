import AppKit
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers

final class Thumbnail {
    let image: NSImage
    let rounded: Bool

    init(image: NSImage, rounded: Bool) {
        self.image = image
        self.rounded = rounded
    }
}

struct ThumbnailGenerator {
    var generate: (_ url: URL, _ side: CGFloat, _ scale: CGFloat, _ iconMode: Bool, _ completion: @escaping (NSImage?, Bool) -> Void) -> AnyObject
    var cancel: (AnyObject) -> Void

    static let quickLook = ThumbnailGenerator { url, side, scale, iconMode, completion in
        let request = QuickLookRequest(url: url, side: side, scale: scale, iconMode: iconMode, completion: completion)
        request.start()
        return request
    } cancel: { request in
        (request as? QuickLookRequest)?.cancel()
    }
}

private final class QuickLookRequest {
    private static let decodeQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private let request: QLThumbnailGenerator.Request
    private let url: URL
    private let pixels: CGFloat
    private let scale: CGFloat
    private let completion: (NSImage?, Bool) -> Void
    private let decode = BlockOperation()

    init(url: URL, side: CGFloat, scale: CGFloat, iconMode: Bool, completion: @escaping (NSImage?, Bool) -> Void) {
        request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side), scale: scale, representationTypes: [.icon, .thumbnail])
        request.iconMode = iconMode
        self.url = url
        pixels = side * scale
        self.scale = scale
        self.completion = completion
    }

    func start() {
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [self] representation, _ in
            let image = representation?.nsImage
            guard representation?.type != .thumbnail, UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true else {
                completion(image, representation?.type == .thumbnail)
                return
            }
            decode.addExecutionBlock { [url, pixels, scale, completion] in
                let decoded = ImageContent.thumbnail(at: url, pixels: pixels, scale: scale)
                completion(decoded ?? image, decoded != nil)
            }
            Self.decodeQueue.addOperation(decode)
        }
    }

    func cancel() {
        QLThumbnailGenerator.shared.cancel(request)
        decode.cancel()
    }
}

enum ImageContent {
    static func thumbnail(at url: URL, pixels: CGFloat, scale: CGFloat) -> NSImage? {
        guard let provider = CGDataProvider(url: url as CFURL), let source = CGImageSourceCreateWithDataProvider(provider, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
    }
}

final class ThumbnailTicket {
    fileprivate let key: NSString
    fileprivate let completion: (Thumbnail) -> Void

    fileprivate init(key: NSString, completion: @escaping (Thumbnail) -> Void) {
        self.key = key
        self.completion = completion
    }
}

@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    private let generator: ThumbnailGenerator
    private let cache = NSCache<NSString, Thumbnail>()
    private var inFlight: [NSString: AnyObject] = [:]
    private var waiters: [NSString: [ThumbnailTicket]] = [:]

    init(generator: ThumbnailGenerator = .quickLook) {
        self.generator = generator
        cache.countLimit = 1500
        cache.totalCostLimit = 400 * 1024 * 1024
    }

    static func wantsThumbnail(_ item: FileItem) -> Bool {
        !item.isFolder && !item.isSymlink && item.size > 0
    }

    static func requestSize(_ size: CGFloat) -> CGFloat {
        size <= 64 ? (size / 16).rounded(.up) * 16 : (size / 64).rounded(.up) * 64
    }

    func cached(for item: FileItem, size: CGFloat) -> Thumbnail? {
        cache.object(forKey: key(item, size))
    }

    @discardableResult
    func thumbnail(for item: FileItem, size: CGFloat, scale: CGFloat, completion: @escaping (Thumbnail) -> Void) -> ThumbnailTicket? {
        guard ThumbnailCache.wantsThumbnail(item) else { return nil }
        let key = key(item, size)
        if let cached = cache.object(forKey: key) {
            completion(cached)
            return nil
        }
        let ticket = ThumbnailTicket(key: key, completion: completion)
        waiters[key, default: []].append(ticket)
        guard inFlight[key] == nil else { return ticket }
        var request: AnyObject?
        request = generator.generate(item.url, ThumbnailCache.requestSize(size), scale, item.isPackage) { image, rounded in
            DispatchQueue.main.async {
                guard let request, self.inFlight[key] === request else { return }
                self.inFlight[key] = nil
                let tickets = self.waiters.removeValue(forKey: key) ?? []
                guard let image else { return }
                let thumbnail = Thumbnail(image: image, rounded: rounded)
                let pixels = Int(image.size.width * image.size.height * scale * scale * 4)
                self.cache.setObject(thumbnail, forKey: key, cost: pixels)
                tickets.forEach { $0.completion(thumbnail) }
            }
        }
        inFlight[key] = request
        return ticket
    }

    func cancel(_ ticket: ThumbnailTicket) {
        let key = ticket.key
        guard var remaining = waiters[key], let index = remaining.firstIndex(where: { $0 === ticket }) else { return }
        remaining.remove(at: index)
        guard remaining.isEmpty else {
            waiters[key] = remaining
            return
        }
        waiters[key] = nil
        if let request = inFlight.removeValue(forKey: key) {
            generator.cancel(request)
        }
    }

    private func key(_ item: FileItem, _ size: CGFloat) -> NSString {
        "\(item.path)|\(item.modified)|\(Int(ThumbnailCache.requestSize(size)))" as NSString
    }
}
