import AppKit
import CoreImage
import Foundation

let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: path) }
let sender = try FrameChannel(url: path)
let reader = try FrameChannel(url: path)
let renderer = Renderer()
let black = CIImage(color: .black).cropped(to: renderer.bounds)
let square = Samples.draw(CGSize(width: 100, height: 100)) {
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: 100, height: 100).fill()
}
func pixel(_ image: CVPixelBuffer, _ x: Int, _ y: Int) -> Int {
    CVPixelBufferLockBaseAddress(image, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
    return Int(
        CVPixelBufferGetBaseAddress(image)!.load(
            fromByteOffset: y * CVPixelBufferGetBytesPerRow(image) + x * 4, as: UInt8.self))
}
func fails(_ expected: GraphError, _ body: () throws -> Void) {
    do {
        try body()
        fatalError("Expected \(expected)")
    } catch { precondition(error as? GraphError == expected) }
}

func testWireLayout() throws {
    // Text above and close to Overlay, Camera below and much farther away.
    let camera = Node(.camera, at: CGPoint(x: 155, y: 308))
    let text = Node(.text, at: CGPoint(x: 520, y: 70))
    var overlay = Node(.overlay, at: CGPoint(x: 763, y: 246), from: camera.id)
    overlay.imageInput = text.id
    let out = Node(.output, at: CGPoint(x: 1001, y: 87), from: overlay.id)
    let graph = Workflow(name: "Price", nodes: [camera, text, overlay, out])
    try graph.validate()
    let cards = graph.nodes.map { WireLayout.Card($0) }
    let layout = WireLayout(cards)
    let blue = Socket(node: overlay.id)
    let purple = Socket(node: overlay.id, secondary: true)
    let upper = CGPoint(x: 763, y: 300)
    let lower = CGPoint(x: 763, y: 368)
    let video = layout.wires.first { $0.socket == blue }!
    let image = layout.wires.first { $0.socket == purple }!
    precondition(video.end == lower && image.end == upper)
    precondition(video.signal == .video && image.signal == .image)
    precondition(!video.crosses(image) && !video.detour && !image.detour)
    precondition(
        WireLayout.Wire(camera.id, blue, .video, video.start, upper)
            .crosses(WireLayout.Wire(text.id, purple, .image, image.start, lower)))
    for zoom: CGFloat in [0.4, 1, 2.4] {
        precondition(layout.hitPort(upper, output: false, layers: graph.nodes, zoom: zoom) == purple)
        precondition(layout.hitPort(lower, output: false, layers: graph.nodes, zoom: zoom) == blue)
        precondition(layout.hitWire(image.start, zoom: zoom) == purple)
        precondition(layout.hitWire(video.start, zoom: zoom) == blue)
    }

    // A drag can change the displayed order before the node position is committed.
    var moved = cards
    moved[1] = WireLayout.Card(text, at: CGPoint(x: 520, y: 550))
    let below = WireLayout(moved)
    precondition(below.port(overlay, false, true) == lower && below.port(overlay, false) == upper)
    precondition(!below.wires[0].crosses(below.wires[1]))
    precondition(WireLayout(cards).port(overlay, false, true) == upper)
    // Both sources are now above the target, with the shorter wire below the longer one
    // at its origin. Only the opposite order clears their actual curves.
    moved[0] = WireLayout.Card(camera, at: CGPoint(x: 0, y: 0))
    moved[1] = WireLayout.Card(text, at: CGPoint(x: 520, y: 35))
    let staggered = WireLayout(moved)
    precondition(staggered.port(overlay, false, true) == upper)
    precondition(!staggered.wires[0].crosses(staggered.wires[1]))
    var branch = Node(.overlay, at: CGPoint(x: 763, y: 590), from: camera.id)
    let logo = Node(.image, at: CGPoint(x: 510, y: 832))
    branch.imageInput = logo.id
    let split = WireLayout(cards + [WireLayout.Card(logo), WireLayout.Card(branch)])
    precondition(split.port(overlay, false, true) == upper)
    precondition(split.port(branch, false).y < split.port(branch, false, true).y)
    overlay.input = nil
    let partial = WireLayout([WireLayout.Card(text), WireLayout.Card(overlay)])
    precondition(partial.wires.count == 1 && partial.wires[0].end == lower)

    // A long wire should go around an intervening card and remain selectable on the detour.
    let source = Node(.camera, at: .zero)
    let end = Node(.preview, at: CGPoint(x: 488, y: 0), from: source.id)
    let block = Node(.image, at: CGPoint(x: 244, y: 0))
    let around = WireLayout([source, block, end].map { WireLayout.Card($0) })
    let wire = around.wires[0]
    precondition(wire.detour && !wire.hits(WireLayout.Card(block)))
    let mid = CGPoint(x: 336, y: wire.path.bounds.maxY > 100 ? 190 : -20)
    precondition(around.hitWire(mid, zoom: 1) == Socket(node: end.id))
    precondition(around.hitWire(CGPoint(x: 336, y: 86), zoom: 1) == nil)

    let far = Node(.preview, at: CGPoint(x: 1100, y: 264), from: camera.id)
    let other = Node(.image, at: CGPoint(x: 276, y: 114))
    var transform = Node(.mirror, at: CGPoint(x: 760, y: -56), from: other.id)
    transform.transform = TransformSettings(image: true)
    let independent = WireLayout([
        WireLayout.Card(camera, at: CGPoint(x: 0, y: -206)), WireLayout.Card(far),
        WireLayout.Card(other), WireLayout.Card(transform),
    ])
    precondition(independent.wires[0].detour && !independent.wires[0].crosses(independent.wires[1]))
}
try testWireLayout()
print("PASS • automatic port order, wire crossings, card avoidance and selection")

let example = Workflow.example(name: "Split")
try example.validate()
precondition(example.outputs.count == 2 && example.path(to: example.outputs[0].id)?.count == 3)
precondition(example.path(to: example.outputs[1].id)?.count == 4)
let mark = Mark(x: 0, y: 0, size: 0.1, opacity: 0.5, softness: 2)
let asset = UUID()
var flow = Workflow.starter(mark: mark, asset: asset)
let camera = flow.nodes[0].id
let first = flow.nodes[1].id
let a = flow.program!
let firstSource = flow.node(first)!.imageInput!
precondition(flow.node(firstSource)?.asset == asset && flow.node(firstSource)?.kind == .image)
let second = try flow.add(.overlay, at: .zero)
let secondIndex = flow.nodes.firstIndex { $0.id == second }!
flow.nodes[secondIndex].mark = mark
flow.nodes[secondIndex].mark.y = 1
flow.nodes[secondIndex].mark.x = 1
try flow.link(firstSource, to: second, secondary: true)
fails(.port) { try flow.link(firstSource, to: second) }
fails(.port) { try flow.link(first, to: second, secondary: true) }
fails(.port) { try flow.link(first, to: firstSource) }
let b = try flow.add(.output, at: .zero)
let local = try flow.add(.preview, at: .zero)
try flow.link(first, to: second)
try flow.link(second, to: b)
try flow.link(first, to: local)
fails(.cycle) { try flow.link(second, to: first) }
fails(.cycle) { try flow.link(first, to: first) }
fails(.port) { try flow.link(a, to: second) }
fails(.port) { try flow.link(first, to: camera) }
fails(.duplicate) { _ = try flow.add(.camera, at: .zero) }
flow.arrange()
try flow.validate()
precondition(flow.path(to: a) == [camera, first, a] && flow.path(to: b) == [camera, first, second, b])
precondition(Set(flow.nodes.map { NSStringFromPoint($0.position) }).count == flow.nodes.count)
var insert = flow
let middle = try insert.add(.watermark, at: .zero, into: Socket(node: a))
precondition(insert.path(to: a) == [camera, first, middle, a])
let inserted = insert.node(middle)!
precondition(inserted.kind == .overlay && insert.node(inserted.imageInput)?.kind == .image)
precondition(insert.nodes.count == flow.nodes.count + 2 && !insert.nodes.contains { $0.kind == .watermark })
precondition(inserted.mark.x == 0.04 && inserted.mark.opacity == Mark().opacity)
insert.remove(first)
precondition(insert.path(to: a) == nil && insert.path(to: b) == nil && insert.path(to: local) == nil)
try insert.validate()

var chained = Workflow.starter()
let cameraShortcut = try chained.quickAdd(.watermark, selected: chained.nodes[0].id)
precondition(
    chained.path(to: chained.program) == [
        chained.nodes[0].id, cameraShortcut, chained.nodes[1].id, chained.program!,
    ])
try chained.validate()
var shortcut = Workflow.starter()
let originalPath = shortcut.path(to: shortcut.program)!
let extra = try shortcut.quickAdd(.watermark, selected: shortcut.program)
let extraSource = shortcut.node(extra)!.imageInput!
precondition(shortcut.path(to: shortcut.program) == Array(originalPath.dropLast()) + [extra, originalPath.last!])
precondition(shortcut.nodes.count == 6 && shortcut.node(extraSource)?.kind == .image)
let air = shortcut.publishingRoute
shortcut.remove(extraSource)
precondition(shortcut.publishingRoute != air && shortcut.node(extra)?.imageInput == nil)
let replacement = try shortcut.quickAdd(.image, selected: extra)
precondition(shortcut.node(extra)?.imageInput == replacement)
let third = try shortcut.quickAdd(.overlay, selected: replacement)
precondition(shortcut.node(third)?.imageInput == replacement && shortcut.node(third)?.input == extra)
let duplicate = try shortcut.add(.overlay, at: .zero, copying: shortcut.node(extra))
precondition(shortcut.node(duplicate)?.imageInput == replacement)
shortcut.remove(replacement)
precondition([third, extra, duplicate].allSatisfy { shortcut.node($0)?.imageInput == nil })
try shortcut.validate()
var nearlyFull = Workflow(name: "Full", nodes: (0..<(Workflow.capacity - 1)).map { _ in Node(.image, at: .zero) })
let unchanged = nearlyFull
fails(.limit) { _ = try nearlyFull.add(.watermark, at: .zero) }
precondition(nearlyFull == unchanged)
print("PASS • image ports, one-step shortcut, source sharing, duplication, removal and capacity")
var dangling = flow
dangling.nodes[1].input = UUID()
fails(.port) { try dangling.validate() }
let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
func testNodeTitles() throws {
    for kind in NodeKind.allCases where kind != .watermark {
        var blank = Workflow(name: "Names")
        let first = try blank.add(kind, at: .zero)
        precondition(blank.node(first)?.title == kind.title)
        if kind != .camera {
            let second = try blank.quickAdd(kind, selected: nil)
            precondition(blank.node(second)?.name == "\(kind.title) 2")
        }
    }
    var pair = Workflow(name: "Shortcut")
    _ = try pair.add(.watermark, at: .zero)
    precondition(pair.nodes.map(\.title) == ["Overlay", "Image"])

    // Recreate a library saved before the toolbox and canvas shared their titles.
    let store = WorkflowStore(directory: root.appendingPathComponent("titles"))
    let old: [(NodeKind, String)] = [
        (.image, "Image Source"), (.image, "Image Source 2"), (.backgroundBlur, "Background Blur"),
        (.replaceBackground, "Replace Background"), (.replaceBackground, "Replace Background 3"),
        (.image, "Image Source West"), (.image, "Company logo"), (.text, "Image Source"),
    ]
    let nodes = old.map { kind, title in
        var node = Node(kind, at: .zero)
        node.name = title
        return node
    }
    var library = Library(Workflow(name: "Old", nodes: nodes))
    var collision = Workflow.starter()
    collision.nodes[1].name = "Image"
    collision.nodes[3].name = "Image Source"
    library.workflows.append(collision)
    var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(library)) as! [String: Any]
    json.removeValue(forKey: "usesShortTitles")
    try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: json).write(to: store.directory.appendingPathComponent("Workflows.json"))
    var updated = try store.load(legacyStyle: nil)
    precondition(updated.active.nodes.map(\.name) == [
        "Image", "Image 2", "Blur", "Wallpaper", "Wallpaper 3", "Image Source West", "Company logo", "Image Source",
    ])
    precondition(updated.workflows[1].nodes.map(\.title) == ["Camera", "Image", "Video Out", "Image 2"])
    precondition(updated.workflows[1].publishingRoute == collision.publishingRoute)
    updated.active.nodes[0].name = "Image Source"
    try store.save(updated)
    let reopened = try store.load(legacyStyle: nil)
    precondition(reopened == updated)
}
try testNodeTitles()
print("PASS • toolbox defaults, numbered nodes, Watermark, legacy titles and custom names")

let store = WorkflowStore(directory: root)
let logo = NSBitmapImageRep(cgImage: square).representation(using: .png, properties: [:])!
try logo.write(to: root.appendingPathComponent("Logo.png"))
var library = try store.load(legacyStyle: JSONEncoder().encode(mark))
let migrated = library.active.nodes[1]
let migratedImage = library.active.node(migrated.imageInput)!
let savedLogo = try Data(contentsOf: store.url(migratedImage.asset!))
precondition(migrated.mark == mark && savedLogo == logo)
library.workflows.append(flow)
library.current = flow.id
try store.save(library)
let restored = try store.load(legacyStyle: nil)
precondition(restored == library)

// Recreate a v1 library with an imported logo, a second independent watermark and a data workflow.
let legacyRoot = root.appendingPathComponent("old")
try FileManager.default.createDirectory(at: legacyRoot, withIntermediateDirectories: true)
let legacyStore = WorkflowStore(directory: legacyRoot)
let legacyAsset = try legacyStore.saveImage(logo)
let legacyCamera = Node(.camera, at: .zero)
var oldMark = Node(.watermark, at: CGPoint(x: 244, y: 0), from: legacyCamera.id)
oldMark.asset = legacyAsset
oldMark.name = "Corner badge"
oldMark.mark = mark
var oldMark2 = Node(.watermark, at: CGPoint(x: 488, y: 0), from: oldMark.id)
oldMark2.mark.visible = false
let oldOut = Node(.output, at: CGPoint(x: 732, y: 0), from: oldMark2.id)
let alternate = Node(.output, at: CGPoint(x: 488, y: 224), from: oldMark.id)
var old = Workflow(name: "Old", nodes: [legacyCamera, oldMark, oldMark2, oldOut, alternate])
old.cameraID = "webcam"
old.program = alternate.id
var v1 = Library(old)
v1.version = 1
v1.workflows.append(.dataExample(name: "Ticker"))
v1.workflows.append(
    Workflow(name: "At capacity", nodes: (0..<64).map { i in Node(.watermark, at: CGPoint(x: i * 244, y: 0)) }))
let originalWorkflows = try JSONEncoder().encode(v1)
let originalURL = legacyRoot.appendingPathComponent("Workflows.json")
try originalWorkflows.write(to: originalURL)
let converted = try legacyStore.load(legacyStyle: nil)
let convertedFlow = converted.active
let convertedLayer = convertedFlow.node(oldMark.id)!
let convertedSource = convertedFlow.node(convertedLayer.imageInput)!
precondition(converted.version == 2 && converted.current == old.id && convertedFlow.cameraID == old.cameraID)
precondition(convertedFlow.program == old.program && convertedFlow.path(to: oldOut.id) == old.path(to: oldOut.id))
precondition(convertedLayer.kind == .overlay && convertedLayer.name == oldMark.name && convertedLayer.mark == mark)
precondition(convertedLayer.position == oldMark.position && convertedLayer.asset == nil)
precondition(convertedSource.kind == .image && convertedSource.asset == legacyAsset)
precondition(convertedFlow.node(oldMark2.id)?.imageInput != convertedSource.id)
precondition(convertedFlow.node(oldMark2.id)?.mark.visible == false)
precondition(converted.workflows[1] == v1.workflows[1] && converted.workflows[2].nodes.count == 128)
precondition(Set(convertedFlow.nodes.map { NSStringFromPoint($0.position) }).count == convertedFlow.nodes.count)
let backupFile = legacyRoot.appendingPathComponent("Workflows-before-0.4.json")
let backupData = try Data(contentsOf: backupFile)
precondition(backupData == originalWorkflows)
let reloaded = try legacyStore.load(legacyStyle: nil)
precondition(reloaded == converted)
var edited = converted
edited.active.name = "Changed name"
try legacyStore.save(edited)
_ = try legacyStore.load(legacyStyle: nil)
let afterReload = try Data(contentsOf: backupFile)
precondition(afterReload == originalWorkflows)
print("PASS • v1 conversion, original IDs, logo, visibility, layout, branches, ticker, full graph and rollback")
var invalid = flow
invalid.nodes[1].input = second
fails(.cycle) { try invalid.validate() }
print("PASS • links, insertion, branching, validation, deletion, arrangement, migration and reload")

var isolated = flow.copy(named: "Variant")
isolated.nodes[1].mark.opacity = 0
precondition(flow.nodes[1].mark.opacity == 0.5 && isolated.id != flow.id)
let assets = [asset: square]
renderer.configure(flow, images: SourceImages(flow, assets: assets))
precondition(Set(renderer.plan.stages.map(\.id)).count == 6 && renderer.plan.stages.count == 6)
let frames = renderer.render(black, all: true)
let result = frames[a]!
let target = renderer.render(black, all: false)[a]!
let center = pixel(result, 64, 64)
let edge = pixel(result, 128, 64)
precondition(center > 90 && center < 210 && edge > 0 && edge < center && pixel(result, 64, 650) == 0)
precondition(frames[first] === frames[local] && frames[first] === frames[a])
precondition(pixel(frames[camera]!, 64, 64) == 0 && pixel(result, 1220, 660) == 0)
precondition(pixel(frames[b]!, 1220, 660) == center && pixel(frames[b]!, 64, 64) == center)
precondition(renderer.render(black, all: false)[second] == nil)
let thumbs = renderer.previews(frames, focus: first)
precondition(thumbs[local]?.width == 1280 && thumbs[b]?.width == 320)
precondition(!reader.read(target))
precondition(sender.write(frames[b]!) && reader.read(target) && pixel(target, 1220, 660) == center)
Thread.sleep(forTimeInterval: 0.55)
precondition(!reader.read(target))
precondition(sender.write(result))
sender.clear()
precondition(!reader.read(target))
flow.program = b
renderer.configure(flow, images: SourceImages(flow, assets: assets))
precondition(renderer.render(black, all: false)[a] == nil && renderer.plan.program == b)
flow.nodes[secondIndex].mark.visible = false
renderer.configure(flow, images: SourceImages(flow, assets: assets))
precondition(pixel(renderer.render(black, all: false)[b]!, 1220, 660) == 0)
renderer.configure(flow, images: SourceImages(flow, assets: [:]))
precondition(renderer.render(black, all: false)[b] == nil)
try flow.link(nil, to: b)
renderer.configure(flow, images: SourceImages(flow, assets: assets))
precondition(renderer.plan.program == nil && renderer.render(black, all: false).isEmpty)
print("PASS • two independent outputs, shared frames, opacity, blur, bypass, missing images and privacy fallback")

// The asymmetric white patch touches two edges to catch both axis and translation errors.
func testTransforms() throws {
    let probe = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 130, height: 80)).composited(
        over: black)
    let cam = Node(.camera, at: .zero)
    let raw = Node(.preview, at: .zero, from: cam.id)
    let out = Node(.output, at: .zero, from: cam.id)
    var g = Workflow(name: "Reflections", nodes: [cam, raw, out])
    let horizontal = try g.quickAdd(.mirror, selected: cam.id)
    let vertical = try g.add(.flipVertical, at: .zero, into: Socket(node: out.id))
    let flipped = try g.add(.flipVertical, at: .zero)
    try g.link(cam.id, to: flipped)
    precondition(g.path(to: out.id) == [cam.id, horizontal, vertical, out.id] && g.node(raw.id)?.input == cam.id)
    fails(.cycle) { try g.link(vertical, to: horizontal) }
    try g.validate()
    renderer.configure(g, images: SourceImages())
    let frames = renderer.render(probe, all: true)
    func corners(_ frame: CVPixelBuffer) -> [Int] {
        precondition(CVPixelBufferGetWidth(frame) == 1280 && CVPixelBufferGetHeight(frame) == 720)
        return [pixel(frame, 0, 0), pixel(frame, 1279, 0), pixel(frame, 0, 719), pixel(frame, 1279, 719)]
    }
    let original = corners(frames[cam.id]!)
    precondition(original.filter { $0 > 250 }.count == 1)
    let leftRight = [original[1], original[0], original[3], original[2]]
    let upDown = [original[2], original[3], original[0], original[1]]
    precondition(corners(frames[horizontal]!) == leftRight)
    precondition(corners(frames[flipped]!) == upDown)
    precondition(corners(frames[out.id]!) == Array(original.reversed()))
    precondition(frames[raw.id] === frames[cam.id] && frames[vertical] === frames[out.id])
    let program = renderer.render(probe, all: false)
    precondition(program[flipped] == nil && program[raw.id] == nil)
    precondition(
        sender.write(program[out.id]!) && reader.read(target) && corners(target) == Array(original.reversed()))
    sender.clear()
    let route = g.publishingRoute
    g.nodes[g.nodes.firstIndex { $0.id == horizontal }!].transform?.enabled = false
    precondition(g.publishingRoute == route)
    renderer.configure(g, images: SourceImages())
    let bypass = renderer.render(probe, all: true)
    precondition(bypass[horizontal] === bypass[cam.id] && corners(bypass[out.id]!) == upDown)
    let duplicate = try g.add(.mirror, at: .zero, copying: g.node(horizontal))
    precondition(g.node(duplicate)?.enabled == false)

    // Placement before vs after Overlay determines whether the logo changes sides.
    var scene = Workflow.starter(mark: mark, asset: asset)
    let head = try scene.quickAdd(.mirror, selected: scene.nodes[0].id)
    let tail = try scene.quickAdd(.mirror, selected: scene.program)
    renderer.configure(scene, images: SourceImages(scene, assets: assets))
    let withLogo = renderer.render(black, all: true)
    precondition(pixel(withLogo[head]!, 64, 64) == 0 && pixel(withLogo[scene.nodes[1].id]!, 64, 64) == center)
    precondition(pixel(withLogo[tail]!, 64, 64) == 0 && pixel(withLogo[tail]!, 1215, 64) == center)
    print(
        "PASS • horizontal, vertical and combined flips, bypass, video branches, overlay order and output pixels")

    var art = Workflow.starter(mark: mark, asset: asset)
    let layer = art.nodes[1]
    let source = art.node(layer.imageInput)!
    let imageRoute = art.publishingRoute
    let upsideDown = try art.add(.flipVertical, at: .zero, into: Socket(node: layer.id, secondary: true))
    let mirror = try art.quickAdd(.mirror, selected: source.id)
    precondition(art.imagePath(to: art.node(layer.id)!.imageInput) == [source.id, mirror, upsideDown])
    precondition(art.node(mirror)?.outputType == .image && art.node(mirror)?.inputType == .image)
    precondition(art.publishingRoute != imageRoute)
    fails(.cycle) { try art.link(upsideDown, to: mirror) }
    fails(.port) { try art.link(art.nodes[0].id, to: upsideDown) }
    fails(.port) { try art.link(mirror, to: layer.id) }
    fails(.port) { _ = try art.add(.watermark, at: .zero, into: Socket(node: layer.id, secondary: true)) }
    try art.validate()
    precondition(Set(art.nodes.map { NSStringFromPoint($0.position) }).count == art.nodes.count)
    let asymmetric = Samples.draw(CGSize(width: 40, height: 24)) {
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 10, height: 6).fill()
    }
    func alphaCorners(_ image: CGImage) -> [Int] {
        precondition(image.width == 40 && image.height == 24)
        let bitmap = NSBitmapImageRep(cgImage: image)
        return [(1, 1), (38, 1), (1, 22), (38, 22)].map {
            bitmap.colorAt(x: $0.0, y: $0.1)!.alphaComponent > 0.5 ? 1 : 0
        }
    }
    let base = alphaCorners(asymmetric)
    precondition(base.reduce(0, +) == 1)
    precondition(art.node(upsideDown)!.position.x < art.node(layer.id)!.position.x)
    let mapped = SourceImages(art, assets: [asset: asymmetric])
    let onlyMirror = mapped.image(for: art.node(mirror)!)!
    let composite = mapped.image(for: art.node(layer.id)!)!
    precondition(alphaCorners(onlyMirror) == [base[1], base[0], base[3], base[2]])
    precondition(alphaCorners(composite) == Array(base.reversed()))
    let same = SourceImages(art, assets: [asset: asymmetric], previous: mapped)
    precondition(same.image(for: art.node(layer.id)!) === composite)
    let missing = SourceImages(art, assets: [:], previous: same)
    precondition(missing.blocks(art.node(layer.id)!))
    renderer.configure(art, images: missing)
    precondition(renderer.render(black, all: true)[art.program!] == nil)
    art.nodes[art.nodes.firstIndex { $0.id == upsideDown }!].transform?.enabled = false
    let partial = SourceImages(art, assets: [asset: asymmetric], previous: same)
    precondition(partial.image(for: art.node(layer.id)!) === onlyMirror)
    var textFlow = Workflow.dataExample(name: "Label")
    let text = textFlow.nodes[5]
    let textID = try textFlow.quickAdd(.mirror, selected: text.id)
    precondition(textFlow.node(textID)!.position.x < textFlow.nodes[1].position.x)
    let textImages = SourceImages(textFlow, assets: [:], text: [text.id: asymmetric])
    precondition(textFlow.node(textID)?.transformsImage == true)
    precondition(alphaCorners(textImages.image(for: textFlow.nodes[1])!) == alphaCorners(onlyMirror))
    let updated = SourceImages(textFlow, assets: [:], text: [text.id: square], previous: textImages)
    precondition(updated.image(for: textFlow.nodes[1])?.width == square.width)
    let expired = SourceImages(textFlow, assets: [:], previous: updated)
    precondition(!expired.blocks(textFlow.nodes[1]) && expired.image(for: textFlow.nodes[1]) == nil)
    let save = WorkflowStore(directory: root.appendingPathComponent("transforms"))
    let before = Library(.starter())
    try save.save(before)
    _ = try save.load(legacyStyle: nil)
    var bundle = Library(g)
    bundle.workflows.append(contentsOf: [art, textFlow])
    try save.save(bundle)
    let roundTrip = try save.load(legacyStyle: nil)
    let backedUp = try JSONDecoder().decode(
        Library.self, from: Data(contentsOf: save.directory.appendingPathComponent("Workflows-before-0.5.json")))
    precondition(roundTrip == bundle && backedUp == before)
    print(
        "PASS • flipped image alpha, caching, text updates, missing images, type checks, persistence and rollback")
}
try testTransforms()

let standard = Workflow.starter()
renderer.configure(standard, images: SourceImages(standard, assets: [:]))
let scene = CIImage(cgImage: Samples.scene)
let start = CACurrentMediaTime()
for _ in 0..<90 {
    autoreleasepool {
        let buffer = renderer.render(scene, all: false)[renderer.plan.program!]!
        precondition(sender.write(buffer) && reader.read(target))
    }
}
print("PASS • 90 synthetic render + transfer cycles in", CACurrentMediaTime() - start, "seconds")
if CommandLine.arguments.count == 2 {
    let cg = renderer.context.createCGImage(CIImage(cvPixelBuffer: target), from: renderer.bounds)!
    try NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: CommandLine.arguments[1]))
}

func waitUntil(_ description: String, seconds: TimeInterval = 4, _ condition: () -> Bool) {
    let end = Date().addingTimeInterval(seconds)
    while !condition() && end.timeIntervalSinceNow > 0 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.025))
    }
    precondition(condition(), description)
}
func testCountdown() throws {
    let defaults = CountdownSettings()
    precondition(defaults.valid && CountdownSettings.label(defaults.duration) == "05:00")
    precondition(CountdownSettings.parse("5") == 300 && CountdownSettings.parse(" 01:04 ") == 64)
    precondition(
        ["", "4:", "1:60", "-1", ":30", "1:23:45", "100"].allSatisfy { CountdownSettings.parse($0) == nil })
    precondition(!CountdownSettings(duration: 60, yellow: 60).valid)
    precondition(!CountdownSettings(duration: 90, yellow: 30, red: 31).valid)
    var timer = Countdown(defaults)
    let start = ContinuousClock.now
    timer.perform(.start, at: start)
    timer.advance(to: start + .milliseconds(239999))
    precondition(timer.seconds == 61 && timer.color == .green)
    timer.perform(.pause, at: start + .seconds(240))
    precondition(timer.seconds == 60 && timer.color == .yellow && timer.phase == .paused)
    timer.advance(to: start + .seconds(500))
    precondition(timer.seconds == 60)
    timer.perform(.start, at: start + .seconds(500))
    timer.perform(.pause, at: start + .milliseconds(500600))
    timer.perform(.start, at: start + .seconds(550))
    timer.advance(to: start + .milliseconds(550400))
    precondition(timer.seconds == 59)
    timer.advance(to: start + .seconds(610))
    precondition(timer.seconds == 0 && timer.color == .red && timer.phase == .finished && timer.nextTick == nil)
    timer.perform(.start, at: start + .seconds(620))
    precondition(timer.phase == .running && timer.seconds == 300)
    timer.perform(.reset, at: start + .seconds(625))
    precondition(timer.phase == .ready && timer.nextTick == nil && timer.color == .green)
    let custom = CountdownSettings(duration: 120, yellow: 45, red: 10)
    timer = Countdown(custom)
    timer.perform(.start, at: start)
    timer.advance(to: start + .seconds(75))
    precondition(timer.color == .yellow)
    timer.advance(to: start + .seconds(110))
    precondition(timer.color == .red && timer.seconds == 10 && timer.phase == .running)

    var attached = Workflow.starter()
    let empty = try attached.add(.overlay, at: .zero)
    let connected = try attached.quickAdd(.countdown, selected: empty)
    precondition(attached.nodes.count == 6 && attached.node(empty)?.imageInput == connected)
    var full = Workflow(name: "Limit", nodes: (0..<127).map { _ in Node(.preview, at: .zero) })
    let socket = Socket(node: full.nodes[0].id)
    fails(.limit) { _ = try full.add(.countdown, at: .zero, into: socket) }
    precondition(full.nodes.count == 127)
    var g = Workflow.starter()
    let oldProgram = g.program!
    let first = g.nodes[1]
    let id = try g.quickAdd(.countdown, selected: first.id)
    let layer = g.node(g.node(oldProgram)!.input)!
    precondition(layer.input == first.id && layer.imageInput == id && layer.mark.x > 0.9 && layer.mark.y < 0.1)
    precondition(g.node(first.id)?.imageInput == first.imageInput && g.node(first.id)?.mark == first.mark)
    precondition(g.node(id)?.outputType == .image && g.publishingRoute!.contains(id))
    fails(.port) { try g.link(id, to: oldProgram) }
    let initialCount = g.nodes.count
    fails(.port) { _ = try g.add(.countdown, at: .zero, into: Socket(node: layer.id, secondary: true)) }
    precondition(g.nodes.count == initialCount)
    let index = g.nodes.firstIndex { $0.id == id }!
    g.nodes[index].countdown = CountdownSettings(duration: 2, yellow: 1)
    let other = try g.add(.countdown, at: .zero, copying: g.node(id))
    precondition(g.node(other)?.preset == g.node(id)?.preset)
    let local = try g.add(.countdown, at: .zero)
    precondition(g.receivers(of: local).isEmpty && g.node(local)?.preset == defaults)
    try g.validate()
    let saved = WorkflowStore(directory: root.appendingPathComponent("countdown"))
    let before = Library(.starter())
    try saved.save(before)
    _ = try saved.load(legacyStyle: nil)
    let after = Library(g)
    try saved.save(after)
    let roundTrip = try saved.load(legacyStyle: nil)
    let backup = try JSONDecoder().decode(
        Library.self,
        from: Data(contentsOf: saved.directory.appendingPathComponent("Workflows-before-0.7.json")))
    precondition(after == roundTrip && before == backup)
    var broken = g
    broken.nodes[index].countdown = CountdownSettings(duration: 0)
    fails(.damaged) { try broken.validate() }

    let clocks = Countdowns()
    clocks.sync(g)
    let ready = clocks.images[id]!
    let route = g.publishingRoute
    clocks.perform(.start, on: id)
    clocks.sync(g)
    precondition(clocks[id]?.phase == .running && clocks[other]?.phase == .ready && ready === clocks.images[id])
    func verifyPixels(_ color: CountdownColor) {
        let images = SourceImages(g, assets: [:], text: clocks.images)
        renderer.configure(g, images: images)
        let frame = renderer.render(black, all: false)[oldProgram]!
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        var pixels = 0
        for y in 25..<125 {
            let row = CVPixelBufferGetBaseAddress(frame)!.advanced(by: y * CVPixelBufferGetBytesPerRow(frame))
                .assumingMemoryBound(to: UInt8.self)
            for x in 1030..<1255 {
                let b = row[4 * x]
                let green = row[4 * x + 1]
                let r = row[4 * x + 2]
                if color == .green && green > 180 && r < 140 { pixels += 1 }
                if color == .yellow && green > 160 && r > 190 && b < 130 { pixels += 1 }
                if color == .red && r > 180 && green < 150 { pixels += 1 }
            }
        }
        precondition(pixels > 300)
    }
    verifyPixels(.green)
    waitUntil("Timer should turn yellow") { clocks[id]?.seconds == 1 }
    verifyPixels(.yellow)
    waitUntil("Timer should end on red") { clocks[id]?.phase == .finished }
    verifyPixels(.red)
    precondition(clocks.images[id] !== ready && route == g.publishingRoute)
    clocks.perform(.start, on: id)
    clocks.sync(g.copy(named: "Independent"))
    precondition(clocks[id]?.phase == .ready)
    g.remove(id)
    clocks.sync(g)
    precondition(clocks[id] == nil && clocks.images[id] == nil)
    clocks.clear()
    print(
        "PASS • countdown deadlines, pause, thresholds, presets, independent nodes and green/yellow/red output pixels"
    )
}
try testCountdown()

let rawSample = #"{"price":142.35,"change":-1.00}"#
let parsedSample = try JSONDocument(Data(rawSample.utf8))
precondition(parsedSample.preview == rawSample)
let document = try JSONDocument(Data(#"{"data":[{"price":14.5}],"key.with.dot":true,"a/b":"value"}"#.utf8))
let price = try document.value("$.data[0].price", decimals: 2)
let flag = try document.value("/key.with.dot")
let escaped = try document.value("/a~1b")
precondition(price == "14.50" && flag == "true" && escaped == "value")
precondition((try? document.value("$.data[1]")) == nil && document.fields.contains("$.data[0].price"))
precondition((try? JSONReader.endpoint("file:///private/test")) == nil)
precondition((try? JSONReader.endpoint("https://user:secret@example.com")) == nil)
precondition((try? JSONDocument(Data(repeating: 32, count: 1_048_577))) == nil)

var ticker = Workflow.dataExample(name: "Data")
try ticker.validate()
let src = ticker.nodes[3].id
let selector = ticker.nodes[4].id
let title = ticker.nodes[5].id
let layer = ticker.nodes[1].id
fails(.port) { try ticker.link(src, to: layer) }
fails(.port) { try ticker.link(title, to: layer) }
fails(.port) { try ticker.link(src, to: layer, secondary: true) }
fails(.port) { try ticker.link(ticker.nodes[0].id, to: selector) }
let feeds = Feeds()
feeds.changed = { feeds.evaluate(ticker) }
feeds.sync(ticker)
waitUntil("Sample did not render") { feeds.status[title]?.image != nil }
precondition(feeds.status[title]?.value == "ACME  $142.35")
renderer.configure(ticker, images: SourceImages(ticker, assets: [:], text: feeds.images))
let rendered = renderer.render(black, all: true)
let overlayFrame = rendered[layer]!
precondition(overlayFrame !== rendered[ticker.nodes[0].id])
let overlayBox = ticker.nodes[1].mark.rect(
    CGSize(width: feeds.images[title]!.width, height: 128), in: renderer.bounds.size)
var visiblePixels = 0
for y in stride(from: Int(overlayBox.minY), to: Int(overlayBox.maxY), by: 3) {
    for x in stride(from: Int(overlayBox.minX), to: Int(overlayBox.maxX), by: 3) {
        if pixel(overlayFrame, x, y) > 90 { visiblePixels += 1 }
    }
}
precondition(visiblePixels > 30, "Expected visible ticker text")
let staticSource = try ticker.add(.image, at: .zero)
try ticker.link(staticSource, to: layer, secondary: true)
let staticImages = SourceImages(ticker, assets: [:], text: feeds.images)
precondition(staticImages.image(for: ticker.node(layer)!) === Samples.logo)
renderer.configure(ticker, images: staticImages)
let stills = renderer.render(black, all: true)
precondition(stills[layer] != nil && stills[layer] !== stills[ticker.nodes[0].id])
try ticker.link(title, to: layer, secondary: true)
ticker.remove(staticSource)
ticker.nodes[4].options.path = "$.missing"
feeds.sync(ticker)
precondition(feeds.images.isEmpty)
renderer.configure(ticker, images: SourceImages(ticker, assets: [:], text: feeds.images))
let passthrough = renderer.render(black, all: true)
precondition(passthrough[layer] === passthrough[ticker.nodes[0].id])
ticker.nodes[4].options.path = "$.price"
ticker.remove(src)
let fileID = try ticker.add(.file, at: .zero)
let jsonFile = root.appendingPathComponent("quote.json")
try Data(#"{"price":41}"#.utf8).write(to: jsonFile)
let bookmark = try jsonFile.bookmarkData(
    options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil,
    relativeTo: nil)
ticker.nodes[ticker.nodes.count - 1].options.bookmark = bookmark
ticker.nodes[ticker.nodes.count - 1].options.interval = 1
try ticker.link(fileID, to: selector)
feeds.sync(ticker)
waitUntil("File did not load") { feeds.status[selector]?.value == "41" }
let currentBadge = feeds.images[title]!
feeds.sync(ticker, refresh: fileID)
precondition(feeds.images[title] === currentBadge)
try Data("invalid".utf8).write(to: jsonFile)
waitUntil("Invalid input should hide text") { feeds.images.isEmpty }
try Data(#"{"price":42}"#.utf8).write(to: jsonFile, options: .atomic)
waitUntil("File did not refresh") { feeds.status[selector]?.value == "42" }
library.workflows.append(ticker)
try store.save(library)
let savedTicker = try store.load(legacyStyle: nil)
precondition(savedTicker == library)
print("PASS • data ports, JSON selection, ticker pixels, file polling, invalid JSON recovery and saved bookmarks")
ticker.remove(fileID)
let endpoint = try ticker.add(.http, at: .zero)
ticker.nodes[ticker.nodes.count - 1].options.endpoint = ProcessInfo.processInfo.environment["LL_TEST_URL"]!
ticker.nodes[ticker.nodes.count - 1].options.interval = 1
try ticker.link(endpoint, to: selector)
feeds.sync(ticker)
waitUntil("Missing HTTP value") { feeds.status[selector]?.value == "1" }
waitUntil("HTTP 503 should hide text") {
    feeds.status[endpoint]?.error?.contains("503") == true && feeds.images.isEmpty
}
waitUntil("HTTP recovery failed") { feeds.status[selector]?.value == "3" }
ticker.nodes[ticker.nodes.count - 1].options.paused = true
feeds.sync(ticker)
precondition(feeds.images.isEmpty && feeds.status[endpoint]?.error == "Paused")
feeds.cancel()
print("PASS • local HTTP polling, failure, recovery and pause")

func testBackgroundSession(workflow: Workflow, quote: URL) throws {
    let directory = root.appendingPathComponent("background")
    let store = WorkflowStore(directory: directory)
    // Reuse the saved file workflow, isolated from the studio's real library.
    var graph = workflow
    let extractor = graph.nodes.first { $0.kind == .extract }!.id
    let timer = try graph.add(.countdown, at: .zero, into: Socket(node: graph.program!))
    try store.save(Library(graph))
    let studio = Studio(store: store)
    studio.openEditor()
    waitUntil("Missing initial previews") {
        studio.feeds.status[extractor]?.value == "42" && !studio.monitor.frames.isEmpty
    }
    studio.countdowns.perform(.start, on: timer)
    let seconds = studio.countdowns[timer]!.seconds
    studio.edit(render: false) { $0.name = "Saved on close" }
    studio.closeEditor()
    let saved = try store.load(legacyStyle: nil)
    precondition(saved.active.name == "Saved on close")
    waitUntil("Previews should be released on close") { studio.monitor.frames.isEmpty }
    try Data(#"{"price":43}"#.utf8).write(to: quote, options: .atomic)
    waitUntil("Feeds and timer should keep advancing with the editor closed") {
        studio.feeds.status[extractor]?.value == "43" && (studio.countdowns[timer]?.seconds ?? seconds) < seconds
    }
    precondition(studio.monitor.frames.isEmpty)
    studio.openEditor()
    waitUntil("Missing restored previews") { !studio.monitor.frames.isEmpty }
    precondition(studio.canUndo && !studio.running && !studio.sending)
    precondition(studio.graph.id == graph.id && studio.countdowns[timer]?.phase == .running)
    studio.closeEditor()
    studio.shutdown()
    precondition(studio.countdowns[timer] == nil && studio.feeds.status.isEmpty)
    print("PASS • closing, background feeds and timers, reopening and quitting without an editor")
}
try testBackgroundSession(workflow: savedTicker.workflows.last!, quote: jsonFile)

try testBackgroundEffects()
try testVideoTools()
