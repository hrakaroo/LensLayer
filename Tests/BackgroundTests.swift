import AppKit
import CoreImage

private final class TestSegmenter: PersonSegmenting {
    var calls = 0
    var result: CIImage?
    func mask(for frame: CVPixelBuffer) -> CIImage? {
        calls += 1
        return result
    }
}

func testBackgroundEffects() throws {
    let mask = TestSegmenter()
    let renderer = Renderer { _ in mask }
    let white = CIImage(color: .white).cropped(to: renderer.bounds)
    let black = CIImage(color: .black).cropped(to: renderer.bounds)
    let left = white.cropped(to: CGRect(x: 0, y: 0, width: 640, height: 720)).composited(over: black)
    mask.result = left
    let camera = Node(.camera, at: .zero)
    var blur = Node(.backgroundBlur, at: .zero, from: camera.id)
    let preview = Node(.preview, at: .zero, from: blur.id)
    var replace = Node(.replaceBackground, at: .zero, from: camera.id)
    replace.asset = UUID()
    replace.effect.feather = 0
    replace.effect.smoothing = 0
    let output = Node(.output, at: .zero, from: replace.id)
    let photo = Samples.draw(CGSize(width: 100, height: 200)) {
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 100, height: 200).fill()
        NSColor.black.setFill()
        NSRect(x: 0, y: 60, width: 100, height: 80).fill()
    }
    let assets = [replace.asset!: photo]
    func graph() -> Workflow {
        Workflow(name: "Backgrounds", nodes: [camera, blur, preview, replace, output])
    }
    func setup(_ flow: Workflow) {
        renderer.configure(flow, images: SourceImages(flow, assets: assets))
    }
    func apply(_ input: CIImage) -> CVPixelBuffer {
        setup(graph())
        return renderer.render(input, all: false)[output.id]!
    }
    let bars = Samples.draw(renderer.bounds.size) {
        NSColor.black.setFill()
        NSRect(origin: .zero, size: renderer.bounds.size).fill()
        NSColor.white.setFill()
        for x in stride(from: 0, to: 1280, by: 16) {
            NSRect(x: x, y: 0, width: 8, height: 720).fill()
        }
    }
    setup(graph())
    let both = renderer.render(CIImage(cgImage: bars), all: true)
    precondition(mask.calls == 1, "Branches should share segmentation")
    let softened = both[preview.id]!
    precondition(pixel(softened, 84, 366) > 240 && pixel(softened, 92, 366) < 15)
    precondition(abs(pixel(softened, 884, 366) - pixel(softened, 892, 366)) < 20)
    let backdrop = both[output.id]!
    precondition(pixel(backdrop, 84, 366) > 240 && pixel(backdrop, 884, 366) < 15)
    precondition(pixel(backdrop, 884, 10) < 15, "Fit the image without stretching or letterboxing")
    let constant = CIImage(color: CIColor(red: 0.45, green: 0.45, blue: 0.45)).cropped(to: renderer.bounds)
    let uniform = renderer.render(constant, all: true)[preview.id]!
    let center = pixel(uniform, 100, 360)
    for x in stride(from: 560, through: 720, by: 4) {
        precondition(abs(pixel(uniform, x, 360) - center) < 5, "Halos around the person")
    }

    replace.effect.edge = 10
    precondition(pixel(apply(white), 635, 360) < 15)
    replace.effect.edge = -10
    precondition(pixel(apply(white), 645, 360) > 240)
    replace.effect.edge = 0
    replace.effect.feather = 5
    precondition((30...225).contains(pixel(apply(white), 640, 360)))
    replace.effect.feather = 0
    replace.effect.smoothing = 1
    mask.result = black
    precondition((80...230).contains(pixel(apply(white), 320, 360)))
    precondition(pixel(apply(white), 320, 360) < 10)
    mask.result = left
    renderer.resetSegmentation()
    precondition(pixel(apply(white), 320, 360) > 245)
    replace.effect.smoothing = 0
    var reflected = graph()
    _ = try reflected.add(.mirror, at: .zero, into: Socket(node: replace.id))
    setup(reflected)
    let mirrored = renderer.render(white, all: false)[output.id]!
    precondition(pixel(mirrored, 320, 360) < 10 && pixel(mirrored, 900, 360) > 245)
    mask.result = white.cropped(to: CGRect(x: 0, y: 360, width: 1280, height: 360)).composited(over: black)
    _ = try reflected.add(.flipVertical, at: .zero, into: Socket(node: replace.id))
    setup(reflected)
    let flipped = renderer.render(white, all: false)[output.id]!
    precondition(pixel(flipped, 450, 180) < 10 && pixel(flipped, 450, 540) > 245)

    var wired = graph()
    let source = try wired.add(.image, at: .zero)
    try wired.link(source, to: replace.id, secondary: true)
    let route = wired.publishingRoute
    precondition(route?.contains(source) == true && wired.node(replace.id)?.kind.hasImageInput == true)
    let imported = UUID()
    wired.nodes[wired.nodes.count - 1].asset = imported
    let sources = SourceImages(wired, assets: [imported: square])
    precondition(sources.image(for: wired.node(replace.id)!) === square)
    let layout = WireLayout(wired.nodes.map { WireLayout.Card($0) })
    let purple = layout.port(wired.node(replace.id)!, false, true)
    precondition(
        layout.hitPort(purple, output: false, layers: [wired.node(replace.id)!], zoom: 1)
            == Socket(node: replace.id, secondary: true))
    mask.result = black
    renderer.configure(wired, images: sources)
    precondition(pixel(renderer.render(black, all: false)[output.id]!, 320, 360) > 240)
    let transformed = try wired.quickAdd(.mirror, selected: source)
    precondition(
        wired.node(replace.id)?.imageInput == transformed && wired.node(transformed)?.transformsImage == true)
    fails(.port) { try wired.link(source, to: blur.id, secondary: true) }
    fails(.port) {
        _ = try wired.add(.backgroundBlur, at: .zero, into: Socket(node: replace.id, secondary: true))
    }
    try wired.validate()

    mask.result = nil
    setup(graph())
    precondition(renderer.render(white, all: false)[output.id] == nil)
    let count = mask.calls
    replace.effect.enabled = false
    setup(graph())
    let bypass = renderer.render(black, all: false)
    precondition(bypass[output.id] === bypass[camera.id] && mask.calls == count)
    blur.effect.blur = 0
    setup(graph())
    let zero = renderer.render(white, all: true)
    precondition(zero[preview.id] === zero[camera.id] && mask.calls == count)
    replace.effect.enabled = true
    renderer.configure(graph(), images: SourceImages(graph(), assets: [:]))
    precondition(renderer.render(white, all: true)[output.id] == nil && mask.calls == count)

    let logo = UUID()
    var flow = Workflow.starter(mark: Mark(x: 1, y: 0, size: 0.1, opacity: 1, softness: 0), asset: logo)
    let effect = try flow.quickAdd(.replaceBackground, selected: flow.program)
    let index = flow.nodes.firstIndex { $0.id == effect }!
    precondition(flow.nodes[1].input == effect && flow.nodes[index].input == flow.nodes[0].id)
    flow.nodes[index].asset = replace.asset
    flow.nodes[index].effect.edge = 3
    let duplicate = try flow.add(.replaceBackground, at: .zero, copying: flow.nodes[index])
    precondition(flow.node(duplicate)?.asset == replace.asset && flow.node(duplicate)?.effect.edge == 3)
    renderer.configure(flow, images: SourceImages(flow, assets: [logo: square, replace.asset!: photo]))
    let offline = renderer.render(white, all: false, live: false)[flow.program!]!
    precondition(pixel(offline, 1220, 60) > 245 && pixel(offline, 1100, 60) < 10 && mask.calls == count)
    let saved = WorkflowStore(directory: root.appendingPathComponent("background-effects"))
    let original = Library(.starter())
    try saved.save(original)
    _ = try saved.load(legacyStyle: nil)
    try saved.save(Library(flow))
    let restored = try saved.load(legacyStyle: nil)
    let backup = try JSONDecoder().decode(
        Library.self,
        from: Data(contentsOf: saved.directory.appendingPathComponent("Workflows-before-1.2.0.json")))
    precondition(restored.active == flow && backup == original)
    let studio = Studio(store: saved)
    studio.focus = flow.program
    studio.quickAdd(.backgroundBlur)
    let inserted = studio.current!.id
    precondition(studio.graph.nodes[1].input == inserted)
    studio.undo()
    precondition(studio.graph == flow)
    studio.redo()
    precondition(studio.graph.node(inserted)?.kind == .backgroundBlur)
    studio.shutdown()
    flow.nodes[index].effect.feather = -1
    fails(.damaged) { try flow.validate() }
    print(
        "PASS • person masks, blur, replacement, shared branches, edges, smoothing, transforms, bypass, watermark and rollback"
    )
}
