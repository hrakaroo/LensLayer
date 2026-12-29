import AppKit
import CoreImage

struct Mark: Codable, Equatable {
    var x = 0.96, y = 0.94, size = 0.21, opacity = 0.62, softness = 0.8
    var visible = true
    func rect(_ source: CGSize, in canvas: CGSize) -> CGRect {
        let scale = min(canvas.width * size / source.width, canvas.height * 0.8 / source.height)
        let w = scale * source.width
        let h = scale * source.height
        return CGRect(x: (canvas.width - w) * x, y: (canvas.height - h) * y, width: w, height: h)
    }
}

private final class Stamp {
    let context: CIContext
    init(context: CIContext) { self.context = context }
    let bounds = CGRect(x: 0, y: 0, width: 1280, height: 720)
    private var stamp: CIImage?
    private var origin = CGPoint.zero
    private var previous: Mark?
    private var source: CGImage?
    func prepare(_ image: CGImage, _ mark: Mark) {
        let box = mark.rect(CGSize(width: image.width, height: image.height), in: bounds.size)
        origin = CGPoint(x: box.minX, y: bounds.height - box.maxY)
        var style = mark
        style.x = 0
        style.y = 0
        guard previous != style || source !== image else { return }
        previous = style
        source = image
        stamp = nil
        guard mark.visible, mark.opacity > 0 else { return }
        // Rasterize only the small logo and its feather margin, once per style change.
        let size = box.size
        let logo = CIImage(cgImage: image).applyingFilter(
            "CILanczosScaleTransform",
            parameters: [kCIInputScaleKey: size.width / CGFloat(image.width), kCIInputAspectRatioKey: 1]
        )
        .applyingGaussianBlur(sigma: mark.softness)
        .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: mark.opacity)])
        let crop = CGRect(origin: .zero, size: size).insetBy(dx: -12, dy: -12).integral
        if let baked = context.createCGImage(
            logo, from: crop, format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB(), deferred: false)
        {
            stamp = CIImage(cgImage: baked).transformed(by: .init(translationX: -12, y: -12))
        }
    }

    func apply(to input: CIImage) -> CIImage? {
        guard let stamp else { return nil }
        return stamp.transformed(by: .init(translationX: origin.x.rounded(), y: origin.y.rounded()))
            .composited(over: input)
    }
}

extension NodeKind {
    fileprivate func reflected(_ input: CIImage) -> CIImage {
        // EXIF 2 reflects horizontally. EXIF 4 reflects vertically, keeping the same pixel bounds.
        switch self {
        case .mirror: return input.oriented(.upMirrored)
        case .flipVertical: return input.oriented(.downMirrored)
        default: return input
        }
    }
}

// Use the same camera-space geometry for video and the person mask, in wire order.
extension Node {
    var changesFraming: Bool {
        enabled && (kind.isTransform || (kind == .cropZoom && framing.zoom > 1))
    }

    func reframe(_ input: CIImage) -> CIImage {
        guard kind == .cropZoom else { return kind.reflected(input) }
        let bounds = input.extent
        let crop = framing
        let scale = crop.zoom
        // UI coordinates start at top left. Core Image starts at bottom left.
        let move = CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: -(scale - 1) * bounds.width * crop.x,
            ty: -(scale - 1) * bounds.height * (1 - crop.y))
        return input.clampedToExtent().transformed(by: move).cropped(to: bounds)
    }
}

extension ColorSettings {
    func apply(to image: CIImage) -> CIImage {
        let adjusted = image.applyingFilter("CIColorControls", parameters: [
            kCIInputBrightnessKey: brightness, kCIInputContrastKey: contrast, kCIInputSaturationKey: saturation,
        ])
        guard warmth != 0 else { return adjusted }
        let shift = warmth * 0.32
        return adjusted.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1 + shift, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 1 - shift, w: 0),
        ])
    }
}

/// Resolve all purple outputs once per edit. The inspector, canvas and renderer use the same images.
struct SourceImages {
    private var images: [UUID: CGImage]
    private var missing = Set<UUID>()
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private var transformedInputs: [UUID: CGImage] = [:]

    init() { images = [:] }
    init(_ graph: Workflow, assets: [UUID: CGImage], text: [UUID: CGImage] = [:], previous: SourceImages? = nil) {
        images = text
        for source in graph.nodes where source.kind == .image || source.kind == .replaceBackground {
            if let asset = source.asset {
                images[source.id] = assets[asset]
                if assets[asset] == nil { missing.insert(source.id) }
            } else {
                images[source.id] = source.kind == .replaceBackground ? Samples.scene : Samples.logo
            }
        }
        // Edges can be rewired in any order. Resolve parents first and materialize shared images once.
        var visited = Set<UUID>()
        for transform in graph.nodes where transform.transformsImage {
            for id in graph.imagePath(to: transform.id) where visited.insert(id).inserted {
                guard let node = graph.node(id), node.transformsImage, let parent = node.input else { continue }
                if missing.contains(parent) { missing.insert(id) }
                guard let image = images[parent] else { continue }
                if !node.enabled {
                    images[id] = image
                } else if previous?.transformedInputs[id] === image, let cached = previous?.images[id] {
                    images[id] = cached
                    transformedInputs[id] = image
                } else {
                    let result = node.kind.reflected(CIImage(cgImage: image))
                    images[id] = Self.context.createCGImage(result, from: result.extent)
                    if images[id] == nil { missing.insert(id) }
                    transformedInputs[id] = image
                }
            }
        }
    }
    func image(for node: Node) -> CGImage? {
        if node.kind.hasImageInput, let input = node.imageInput { return images[input] }
        return images[node.id]
    }
    // Do not silently publish a route with a missing imported logo. An unavailable data label can wait.
    func blocks(_ node: Node) -> Bool {
        if node.kind == .replaceBackground { return node.enabled && image(for: node) == nil }
        return node.mark.visible && node.mark.opacity > 0 && node.imageInput.map(missing.contains) == true
    }
}

/// Compiled on graph edits and badge changes. The same upstream stage may serve many sinks.
struct RenderPlan {
    let stages: [Node]
    let active: Set<UUID>
    let program: UUID?
    let fileRoutes: [UUID: Set<UUID>]
    let geometry: [UUID: [Node]]
    init(_ workflow: Workflow) {
        let paths = workflow.nodes.compactMap { workflow.path(to: $0.id) }
        var visited = Set<UUID>()
        stages = paths.flatMap { $0 }.compactMap { id in
            visited.insert(id).inserted ? workflow.node(id) : nil
        }
        let route = workflow.path(to: workflow.program) ?? []
        active = Set(route)
        program = route.last
        var destinations = [UUID: Set<UUID>]()
        var transforms = [UUID: [Node]]()
        for node in stages {
            if node.kind.isFileOutput { destinations[node.id] = Set(workflow.path(to: node.id) ?? []) }
            if node.needsSegmentation {
                transforms[node.id] = (workflow.path(to: node.id) ?? []).compactMap(workflow.node)
                    .filter(\.changesFraming)
            }
        }
        fileRoutes = destinations
        geometry = transforms
    }
}

final class Renderer {
    let context = CIContext(options: [.cacheIntermediates: false])
    let bounds = CGRect(x: 0, y: 0, width: 1280, height: 720)
    private var stamps: [UUID: Stamp] = [:]
    private var blocked = Set<UUID>()
    private(set) var plan = RenderPlan(Workflow(name: "Empty"))
    private var pool: CVPixelBufferPool?
    private let backgrounds: BackgroundRenderer

    init(segmenter: @escaping (BackgroundSettings.Quality) -> PersonSegmenting = VisionSegmenter.init) {
        backgrounds = BackgroundRenderer(create: segmenter)
        let props: [CFString: Any] = [
            kCVPixelBufferWidthKey: 1280, kCVPixelBufferHeightKey: 720,
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary,
        ]
        CVPixelBufferPoolCreate(nil, nil, props as CFDictionary, &pool)
    }

    func configure(_ workflow: Workflow, images: SourceImages) {
        plan = RenderPlan(workflow)
        backgrounds.configure(plan.stages, images: images, bounds: bounds, context: context)
        blocked = Set(plan.stages.filter(images.blocks).map(\.id))
        var next: [UUID: Stamp] = [:]
        for node in plan.stages where node.kind == .overlay {
            guard let image = images.image(for: node) else { continue }
            let overlay = stamps[node.id] ?? Stamp(context: context)
            overlay.prepare(image, node.mark)
            next[node.id] = overlay
        }
        stamps = next
    }

    private func fit(_ input: CIImage) -> CIImage {
        let scale = max(bounds.width / input.extent.width, bounds.height / input.extent.height)
        let base = input.transformed(by: .init(scaleX: scale, y: scale))
        return base.transformed(
            by: .init(
                translationX: bounds.midX - base.extent.midX,
                y: bounds.midY - base.extent.midY)
        ).cropped(to: bounds)
    }

    private func rasterize(_ result: CIImage) -> CVPixelBuffer? {
        var output: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output) == 0, let output else { return nil }
        context.render(result, to: output, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
        return output
    }

    // Materialize once at each branch. Preview/Out and bypassed nodes alias the source buffer.
    func resetSegmentation() { backgrounds.reset() }

    func render(
        _ input: CIImage, all: Bool, live: Bool = true, publishing: Bool = true,
        recording: UUID? = nil, snapshot: UUID? = nil
    ) -> [UUID: CVPixelBuffer] {
        let movie = recording.flatMap { plan.fileRoutes[$0] }
        let still = snapshot.flatMap { plan.fileRoutes[$0] }
        backgrounds.beginFrame()
        var frames: [UUID: CVPixelBuffer] = [:]
        var camera: CVPixelBuffer?
        for stage in plan.stages {
            guard all || (publishing && plan.active.contains(stage.id))
                || movie?.contains(stage.id) == true || still?.contains(stage.id) == true else { continue }
            if stage.kind == .camera {
                camera = rasterize(fit(input))
                frames[stage.id] = camera
                continue
            }
            guard let parent = stage.input, let frame = frames[parent] else { continue }
            if blocked.contains(stage.id) { continue }
            if stage.needsSegmentation, let camera {
                guard let result = backgrounds.apply(stage, to: CIImage(cvPixelBuffer: frame), camera: camera,
                    geometry: plan.geometry[stage.id] ?? [], live: live) else { continue }
                frames[stage.id] = rasterize(result)
            } else if stage.changesFraming {
                frames[stage.id] = rasterize(stage.reframe(CIImage(cvPixelBuffer: frame)))
            } else if stage.kind == .colorCorrection, stage.enabled, stage.correction != ColorSettings() {
                frames[stage.id] = rasterize(stage.correction.apply(to: CIImage(cvPixelBuffer: frame)))
            } else if let stamp = stamps[stage.id], stage.mark.visible && stage.mark.opacity > 0 {
                guard let result = stamp.apply(to: CIImage(cvPixelBuffer: frame)) else { continue }
                frames[stage.id] = rasterize(result)
            } else {
                frames[stage.id] = frame
            }
        }
        return frames
    }

    func previews(_ frames: [UUID: CVPixelBuffer], focus: UUID?) -> [UUID: CGImage] {
        var images: [UUID: CGImage] = [:]
        var cache: [ObjectIdentifier: CGImage] = [:]
        let focusFrame = focus.flatMap { frames[$0] }
        for (id, buffer) in frames {
            let key = ObjectIdentifier(buffer)
            if let existing = cache[key] {
                images[id] = existing
                continue
            }
            let scale = buffer === focusFrame ? 1.0 : 0.25
            let image = CIImage(cvPixelBuffer: buffer).transformed(by: .init(scaleX: scale, y: scale))
            let cg = context.createCGImage(
                image, from: image.extent, format: .BGRA8,
                colorSpace: CGColorSpaceCreateDeviceRGB(), deferred: false)
            cache[key] = cg
            images[id] = cg
        }
        return images
    }
}

enum Samples {
    static func draw(_ size: CGSize, _ body: () -> Void) -> CGImage {
        let ctx = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        body()
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }
    static let logo = draw(CGSize(width: 820, height: 160)) {
        NSColor.white.setFill()
        for i in 0...2 {
            let y = CGFloat(i * 48 + 9)
            let p = NSBezierPath()
            p.move(to: CGPoint(x: 8, y: y + 22))
            for point in [(78, 44), (148, 22), (78, 0)] {
                p.line(to: CGPoint(x: CGFloat(point.0), y: y + CGFloat(point.1)))
            }
            p.close()
            p.fill()
        }
        ("LensLayer" as NSString).draw(
            at: CGPoint(x: 170, y: 6),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 126, weight: .bold), .foregroundColor: NSColor.white,
            ])
    }
    static let scene = draw(CGSize(width: 1280, height: 720)) {
        func color(_ rgb: Int) -> NSColor {
            NSColor(
                srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        NSGradient(colors: [color(0xffac83), color(0xfdd5aa), color(0x7294ac)])!.draw(
            in: NSRect(x: 0, y: 0, width: 1280, height: 720), angle: 90)
        color(0xffefd0).setFill()
        NSBezierPath(ovalIn: NSRect(x: 810, y: 322, width: 155, height: 155)).fill()
        for (i, shade) in [0xc38c84, 0x956e79, 0x625872, 0x364461, 0x192c43].enumerated() {
            let p = NSBezierPath()
            p.move(to: .zero)
            for x in 0...1280 {
                let a = Double(x)
                let b = Double(i)
                var y = 348 - b * 67 + 67 * cos(a / 190 + b * 1.7)
                y += 28 * sin(a / 79 + b * 4) + 9 * cos(a / 27 + b) + 3 * sin(a / 6)
                p.line(to: CGPoint(x: a, y: y))
            }
            p.line(to: CGPoint(x: 1280, y: 0))
            color(shade).setFill()
            p.fill()
        }
    }
}
