import CoreImage
import Vision

protocol PersonSegmenting {
    func mask(for frame: CVPixelBuffer) -> CIImage?
}

/// Reuse Vision's stateful request for consecutive frames from the same camera.
final class VisionSegmenter: PersonSegmenting {
    private let request = VNGeneratePersonSegmentationRequest()
    private let queue = DispatchQueue(label: "LensLayer.segmentation", qos: .userInitiated)
    private let lock = NSLock()
    private var latest: CIImage?
    private var busy = false

    init(quality: BackgroundSettings.Quality) {
        switch quality {
        case .fast: request.qualityLevel = .fast
        case .balanced: request.qualityLevel = .balanced
        case .accurate: request.qualityLevel = .accurate
        }
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
    }

    func mask(for frame: CVPixelBuffer) -> CIImage? {
        // After the first mask, use the latest completed analysis and allow just one
        // request in flight. A slower model must not queue up stale camera frames.
        lock.lock()
        if busy {
            defer { lock.unlock() }
            return latest
        }
        guard let ready = latest else {
            lock.unlock()
            let first = analyze(frame)
            lock.withLock { latest = first }
            return first
        }
        busy = true
        lock.unlock()
        queue.async { [self] in
            let result = analyze(frame)
            lock.withLock {
                latest = result
                busy = false
            }
        }
        return ready
    }

    private func analyze(_ frame: CVPixelBuffer) -> CIImage? {
        do {
            try VNImageRequestHandler(cvPixelBuffer: frame, orientation: .up).perform([request])
            guard let pixels = request.results?.first?.pixelBuffer else { return nil }
            // Mask values are coverage, so don't apply a display color transform.
            return CIImage(cvPixelBuffer: pixels, options: [.colorSpace: NSNull()])
        } catch {
            return nil
        }
    }
}

/// Runs on the capture queue. Always segment the clean camera, before any branch graphics.
final class BackgroundRenderer {
    typealias Quality = BackgroundSettings.Quality
    private struct Stream {
        let segmenter: PersonSegmenting
        var last: CIImage?
        var current: CIImage?
        var frame = -1
    }
    private struct Backdrop {
        let source: CGImage
        let fitted: CIImage
    }
    private let create: (Quality) -> PersonSegmenting
    private var streams = [Quality: Stream]()
    private var backdrops = [UUID: Backdrop]()
    private var frame = 0

    init(create: @escaping (Quality) -> PersonSegmenting) { self.create = create }

    func reset() { streams.removeAll() }

    func configure(_ stages: [Node], images: SourceImages, bounds: CGRect, context: CIContext) {
        let effects = stages.filter { $0.needsSegmentation }
        let qualities = Set(effects.map { $0.effect.quality })
        streams = streams.filter { qualities.contains($0.key) }
        var next = [UUID: Backdrop]()
        for node in effects where node.kind == .replaceBackground {
            guard let source = images.image(for: node) else { continue }
            if let old = backdrops[node.id], old.source === source {
                next[node.id] = old
                continue
            }
            let scale = max(bounds.width / CGFloat(source.width), bounds.height / CGFloat(source.height))
            let scaled = CIImage(cgImage: source).transformed(by: .init(scaleX: scale, y: scale))
            let fitted = scaled.transformed(
                by: .init(
                    translationX: bounds.midX - scaled.extent.midX, y: bounds.midY - scaled.extent.midY
                )
            ).composited(over: CIImage(color: .black))
            if let baked = context.createCGImage(
                fitted, from: bounds, format: .BGRA8,
                colorSpace: CGColorSpaceCreateDeviceRGB(), deferred: false)
            {
                next[node.id] = Backdrop(source: source, fitted: CIImage(cgImage: baked))
            }
        }
        backdrops = next
    }

    func beginFrame() { frame += 1 }

    private func mask(_ camera: CVPixelBuffer, settings: BackgroundSettings) -> CIImage? {
        let quality = settings.quality
        var stream = streams[quality] ?? Stream(segmenter: create(quality))
        if stream.frame != frame {
            // Keep just one previous raw mask. Never build a recursive CIImage chain.
            stream.last = stream.frame == frame - 1 ? stream.current : nil
            stream.current = stream.segmenter.mask(for: camera)
            stream.frame = frame
            streams[quality] = stream
        }
        guard let current = stream.current else { return nil }
        guard settings.smoothing > 0, let last = stream.last, last !== current,
            last.extent == current.extent
        else {
            return current
        }
        return current.applyingFilter(
            "CIDissolveTransition",
            parameters: [
                kCIInputTargetImageKey: last, kCIInputTimeKey: settings.smoothing * 0.5,
            ])
    }

    func apply(
        _ node: Node, to input: CIImage, camera: CVPixelBuffer,
        geometry: [Node], live: Bool
    ) -> CIImage? {
        let settings = node.effect
        let bounds = input.extent
        // The built-in landscape has no person. Avoid running Vision on every offline edit.
        var matte = CIImage(color: .black).cropped(to: bounds)
        if live {
            guard let raw = mask(camera, settings: settings), !raw.extent.isEmpty else { return nil }
            let scale = CGAffineTransform(
                scaleX: bounds.width / raw.extent.width, y: bounds.height / raw.extent.height)
            matte = raw.clampedToExtent().transformed(by: scale).cropped(to: bounds)
            for transform in geometry { matte = transform.reframe(matte) }
            matte = matte.clampedToExtent()
            if settings.edge != 0 {
                matte = matte.applyingFilter(
                    settings.edge > 0 ? "CIMorphologyMinimum" : "CIMorphologyMaximum",
                    parameters: [kCIInputRadiusKey: abs(settings.edge)])
            }
            if settings.feather > 0 { matte = matte.applyingGaussianBlur(sigma: settings.feather) }
            matte = matte.cropped(to: bounds)
        }

        let background: CIImage
        if node.kind == .backgroundBlur {
            // Blur the room without bleeding a soft copy of the subject around their outline.
            let room = CIImage(color: .clear).cropped(to: bounds).applyingFilter(
                "CIBlendWithRedMask",
                parameters: [
                    kCIInputBackgroundImageKey: input, kCIInputMaskImageKey: matte,
                ])
            let blurred = room.clampedToExtent().applyingGaussianBlur(sigma: settings.blur).cropped(
                to: bounds)
            // CIColorMatrix already works in unpremultiplied color. Set only the opacity.
            background = blurred.applyingFilter(
                "CIColorMatrix",
                parameters: [
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                ])
        } else {
            guard let fitted = backdrops[node.id]?.fitted else { return nil }
            background = fitted
        }
        return input.applyingFilter(
            "CIBlendWithRedMask",
            parameters: [
                kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: matte,
            ]
        ).cropped(to: bounds)
    }
}

extension Node {
    var needsSegmentation: Bool {
        kind.isBackground && enabled && (kind == .replaceBackground || effect.blur > 0)
    }
}
