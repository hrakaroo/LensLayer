import AppKit
import Combine
import SwiftUI

extension Signal {
    var color: NSColor {
        switch self {
        case .video: return NSColor(rgb: 0x79baff)
        case .json: return NSColor(rgb: 0x4ee5aa)
        case .value: return NSColor(rgb: 0xc6e875)
        case .image: return NSColor(rgb: 0xc29aff)
        }
    }
}

extension NodeKind {
    var symbol: String {
        switch self {
        case .cropZoom: return "crop"
        case .colorCorrection: return "slider.horizontal.3"
        case .record: return "record.circle"
        case .snapshot: return "camera"
        case .http: return "network"
        case .file: return "doc.text"
        case .sample: return "curlybraces"
        case .extract: return "line.3.horizontal.decrease"
        case .text: return "textformat"
        case .countdown: return "timer"
        case .overlay: return "square.2.layers.3d"
        case .camera: return "video.fill"
        case .mirror: return "arrow.left.and.right"
        case .flipVertical: return "arrow.up.and.down"
        case .backgroundBlur: return "person.crop.rectangle"
        case .replaceBackground: return "person.crop.rectangle.stack"
        case .image: return "photo"
        case .watermark: return "photo.on.rectangle.angled"
        case .preview: return "eye"
        case .output: return "rectangle.on.rectangle"
        }
    }
    var tint: NSColor {
        switch self {
        case .file, .http, .sample: return Signal.json.color
        case .extract: return Signal.value.color
        case .image, .text, .countdown, .overlay, .watermark: return Signal.image.color
        case .record: return NSColor(rgb: 0xff807f)
        case .snapshot: return NSColor(rgb: 0x61e2c3)
        case .mirror, .flipVertical, .cropZoom, .colorCorrection: return NSColor(rgb: 0x69d9eb)
        case .backgroundBlur, .replaceBackground: return NSColor(rgb: 0xffbd82)
        case .camera: return NSColor(rgb: 0x77b5ff)
        case .preview: return NSColor(rgb: 0xffbe76)
        case .output: return NSColor(rgb: 0x61e2c3)
        }
    }
}
extension NSColor {
    convenience init(rgb: Int) {
        self.init(
            srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}
final class Viewport: ObservableObject {
    weak var view: GraphView?
    @Published var percent = 100
}

struct Workspace: NSViewRepresentable {
    @ObservedObject var studio: Studio
    let viewport: Viewport
    func makeNSView(context: Context) -> GraphView {
        let view = GraphView(studio: studio, viewport: viewport)
        viewport.view = view
        return view
    }
    func updateNSView(_ view: GraphView, context: Context) {
        view.refresh()
    }
}

/// Native mouse handling keeps the node, wire and external drop positions in one coordinate space.
final class GraphView: NSView {
    private let studio: Studio
    private let viewport: Viewport
    private var observation: AnyCancellable?
    private let size = WireLayout.size
    private var routing = WireLayout([])
    private var offset = CGPoint.zero
    private var zoom: CGFloat = 1
    private var fitToken = -1
    private var previousSize = CGSize.zero
    private var automaticFit = true
    private var hover: CGPoint?
    private var drag: Drag?
    private var dropPoint: CGPoint?
    private var dropEdge: Socket?
    private var menuID: UUID?
    private var selectedEdge: Socket?
    private var menuSecondary = false
    private var tracking: NSTrackingArea?
    private let accent = NSColor(rgb: 0x69e4c5)
    private let muted = NSColor(rgb: 0xabb1bf)
    private enum Drag {
        case move(UUID, CGPoint, CGPoint)
        case connect(Socket, Bool, CGPoint)
        case pan(CGPoint, CGPoint)
    }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    init(studio: Studio, viewport: Viewport) {
        self.studio = studio
        self.viewport = viewport
        super.init(frame: .zero)
        observation = studio.monitor.$frames.sink { [weak self] _ in self?.needsDisplay = true }
        setAccessibilityElement(true)
        setAccessibilityLabel("Workflow canvas")
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
            owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }
    override func layout() {
        super.layout()
        if bounds.size != previousSize {
            if automaticFit {
                fit()
            } else {
                offset.x += (bounds.width - previousSize.width) / 2
                offset.y += (bounds.height - previousSize.height) / 2
            }
            previousSize = bounds.size
        }
    }
    func refresh() {
        if studio.fitRequest != fitToken {
            fitToken = studio.fitRequest
            fit()
        }
        if let edge = selectedEdge {
            let n = studio.graph.node(edge.node)
            if studio.focus != edge.node || (edge.secondary ? n?.imageInput : n?.input) == nil {
                selectedEdge = nil
            }
        }
        needsDisplay = true
    }
    func fit() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        automaticFit = true
        let box = studio.graph.nodes.reduce(CGRect.null) { $0.union(CGRect(origin: $1.position, size: size)) }
        if box.isNull {
            zoom = 1
            offset = CGPoint(x: bounds.midX, y: bounds.midY)
        } else {
            zoom = max(0.02, min(1.15, (bounds.width - 68) / box.width, (bounds.height - 140) / box.height))
            offset = CGPoint(x: bounds.midX - box.midX * zoom, y: bounds.midY - box.midY * zoom)
        }
        report()
    }
    private func report() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.viewport.percent = Int((self.zoom * 100).rounded())
        }
        needsDisplay = true
    }
    func scale(_ factor: CGFloat, around point: CGPoint? = nil) {
        let anchor = point ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let location = world(anchor)
        zoom = min(2.4, max(min(zoom, 0.15), zoom * factor))
        offset = CGPoint(x: anchor.x - location.x * zoom, y: anchor.y - location.y * zoom)
        automaticFit = false
        report()
    }
    private func world(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - offset.x) / zoom, y: (p.y - offset.y) / zoom) }
    private func screen(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    private func position(_ node: Node) -> CGPoint {
        if case .move(let id, _, let p) = drag, id == node.id { return p }
        return node.position
    }
    private func wireLayout() -> WireLayout {
        // During a move, use the live position. New video frames and zoom changes reuse the paths.
        let cards = studio.graph.nodes.map { WireLayout.Card($0, at: position($0)) }
        if routing.cards != cards { routing = WireLayout(cards) }
        return routing
    }
    private var layers: [Node] {
        let nodes = studio.graph.nodes
        guard let focus = studio.current else { return nodes }
        return nodes.filter { $0.id != focus.id } + [focus]
    }
    private func hitNode(_ p: CGPoint) -> Node? {
        layers.reversed().first { CGRect(origin: position($0), size: size).contains(p) }
    }
    private func hitPort(_ p: CGPoint, output: Bool) -> Socket? {
        wireLayout().hitPort(p, output: output, layers: layers, zoom: zoom)
    }
    private func hitWire(_ p: CGPoint) -> Socket? {
        wireLayout().hitWire(p, zoom: zoom)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(rgb: 0x111418).setFill()
        bounds.fill()
        let spacing = max(11, 22 * zoom)
        let dots = NSBezierPath()
        for x in stride(
            from: offset.x.truncatingRemainder(dividingBy: spacing), through: bounds.width, by: spacing)
        {
            for y in stride(
                from: offset.y.truncatingRemainder(dividingBy: spacing), through: bounds.height, by: spacing)
            {
                dots.appendOval(in: CGRect(x: x, y: y, width: 1.6, height: 1.6))
            }
        }
        NSColor(rgb: 0x363b44).setFill()
        dots.fill()
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let transform = NSAffineTransform()
        transform.translateX(by: offset.x, yBy: offset.y)
        transform.scale(by: zoom)
        transform.concat()
        let graph = studio.graph
        let live = studio.sending ? Set(graph.publishingRoute ?? []) : []
        let wiring = wireLayout()
        for wire in wiring.wires {
            let socket = wire.socket, a = wire.start, b = wire.end
            let path = wire.path
            let highlighted = socket == dropEdge || socket == selectedEdge
            let active = studio.sending && live.contains(socket.node)
            (highlighted ? NSColor.systemOrange : wire.signal.color).setStroke()
            path.lineWidth = highlighted || active ? 3.5 : 2.2
            path.stroke()
            if !wire.detour && b.x - a.x > 40 && abs(a.y - b.y) < 10 {
                let x = (a.x + b.x) * 0.5
                let y = (a.y + b.y) * 0.5
                let arrow = NSBezierPath()
                arrow.move(to: CGPoint(x: x - 3, y: y - 4))
                arrow.line(to: CGPoint(x: x + 3, y: y))
                arrow.line(to: CGPoint(x: x - 3, y: y + 4))
                arrow.lineWidth = 2
                arrow.stroke()
            }
        }
        if case .connect(let id, let output, let end) = drag, let n = graph.node(id.node) {
            let start = wiring.port(n, output, id.secondary)
            let path = output ? WireLayout.curve(start, end) : WireLayout.curve(end, start)
            (id.secondary ? Signal.image.color : (output ? n.outputType : n.inputType)?.color ?? .white)
                .setStroke()
            path.lineWidth = 2.5
            path.setLineDash([6, 4], count: 2, phase: 0)
            path.stroke()
        }
        for node in layers { drawCard(node, wiring: wiring) }
        if let p = dropPoint {
            let frame = CGRect(
                x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height)
            let path = NSBezierPath(roundedRect: frame, xRadius: 12, yRadius: 12)
            accent.withAlphaComponent(0.12).setFill()
            path.fill()
            accent.setStroke()
            path.setLineDash([5, 3], count: 2, phase: 0)
            path.stroke()
        }
    }

    private func label(_ text: String, at point: CGPoint, width: CGFloat, font: NSFont, color: NSColor) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(
            in: CGRect(origin: point, size: CGSize(width: width, height: 20)),
            withAttributes: [.foregroundColor: color, .font: font, .paragraphStyle: style])
    }
    private func drawCard(_ n: Node, wiring: WireLayout) {
        let p = position(n)
        let rect = CGRect(origin: p, size: size)
        let card = NSBezierPath(roundedRect: rect, xRadius: 13, yRadius: 13)
        let focused = n.id == studio.focus
        let tint = n.kind.tint
        if focused {
            let ring = NSBezierPath(roundedRect: rect.insetBy(dx: -4, dy: -4), xRadius: 17, yRadius: 17)
            tint.withAlphaComponent(0.14).setFill()
            ring.fill()
        }
        NSColor(rgb: 0x22262e).setFill()
        card.fill()
        (focused ? tint : NSColor(rgb: hover.map(rect.contains) == true ? 0x747d8b : 0x434955)).setStroke()
        card.lineWidth = focused ? 1.8 : 1
        card.stroke()
        let config = NSImage.SymbolConfiguration(paletteColors: [tint])
        if let symbol = NSImage(systemSymbolName: n.kind.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        {
            let height = min(17, 18 * symbol.size.height / symbol.size.width)
            symbol.draw(
                in: CGRect(x: p.x + 12, y: p.y + 20 - height / 2, width: 18, height: height),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        label(
            n.title, at: CGPoint(x: p.x + 38, y: p.y + 11), width: 136,
            font: .systemFont(ofSize: 13, weight: .semibold), color: .white)
        let preview = CGRect(x: p.x + 12, y: p.y + 40, width: 160, height: 90)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: preview, xRadius: 6, yRadius: 6).addClip()
        NSColor(rgb: 0x13161c).setFill()
        preview.fill()
        let data = studio.feeds.status[n.id]
        let graphic = studio.images.image(for: n)
        let connected =
            n.video
            ? studio.graph.path(to: n.id) != nil
            : (n.outputType == .image ? graphic != nil : data?.error == nil)
        if !n.video {
            if let badge = graphic, let ctx = NSGraphicsContext.current?.cgContext {
                let scale = min(144 / CGFloat(badge.width), 78 / CGFloat(badge.height))
                let w = scale * CGFloat(badge.width)
                let h = scale * CGFloat(badge.height)
                ctx.translateBy(x: preview.midX - w / 2, y: preview.midY + h / 2)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(badge, in: CGRect(x: 0, y: 0, width: w, height: h))
            } else {
                let summary =
                    n.kind == .image
                    ? "Missing image"
                    : (n.transformsImage ? "Waiting for image" : String((data?.preview ?? "Loading…").prefix(200)))
                (summary as NSString).draw(
                    in: preview.insetBy(dx: 9, dy: 10),
                    withAttributes: [
                        .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
                        .foregroundColor: data?.error == nil ? tint : muted,
                    ])
            }
        } else if connected, let image = studio.monitor.frames[n.id],
            let ctx = NSGraphicsContext.current?.cgContext
        {
            ctx.translateBy(x: preview.minX, y: preview.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(origin: .zero, size: preview.size))
        } else {
            label(
                studio.images.blocks(n) ? "Missing image" : (connected ? "Waiting for video" : "Connect an input"),
                at: CGPoint(x: p.x + 45, y: p.y + 78),
                width: 124, font: .systemFont(ofSize: 11, weight: .medium), color: muted)
        }
        NSGraphicsContext.restoreGraphicsState()
        let info: String
        switch n.kind {
        case .http, .file: info = n.options.paused ? "Paused" : "Every \(n.options.interval)s"
        case .sample: info = "Static JSON"
        case .extract: info = n.options.path
        case .text: info = "Text image"
        case .countdown: info = studio.countdowns[n.id]?.phase.rawValue ?? "Ready"
        case .cropZoom:
            info = n.enabled ? String(format: "%.2f× zoom", n.framing.zoom) : "Bypassed"
        case .colorCorrection:
            info = !n.enabled ? "Bypassed" : (n.correction == ColorSettings() ? "Neutral" : "Adjusted")
        case .record:
            if studio.recordingID == n.id { info = "Recording · MP4" }
            else if studio.finishingID == n.id { info = "Finishing…" }
            else { info = n.folder == nil ? "Choose folder" : "MP4 · Video only" }
        case .snapshot:
            info = studio.snapshotID == n.id ? "Saving…" : (n.folder == nil ? "Choose folder" : "PNG · 1280 × 720")
        case .mirror: info = n.enabled ? "Left ↔ Right" : "Bypassed"
        case .flipVertical: info = n.enabled ? "Top ↕ Bottom" : "Bypassed"
        case .backgroundBlur:
            info = n.needsSegmentation ? "Blur · \(Int(n.effect.blur)) px" : "Bypassed"
        case .replaceBackground:
            if !n.enabled { info = "Bypassed" }
            else if studio.images.blocks(n) { info = "Missing image" }
            else { info = studio.graph.node(n.imageInput)?.title ?? n.imageName ?? "Built-in landscape" }
        case .overlay:
            if !n.mark.visible || n.mark.opacity == 0 {
                info = "Bypassed"
            } else if studio.images.blocks(n) {
                info = "Missing image"
            } else if graphic == nil {
                info = "Waiting for image"
            } else {
                info = "\(Int((n.mark.opacity * 100).rounded()))% opacity"
            }
        case .camera: info = studio.running ? "Live camera" : "Sample scene"
        case .image: info = n.imageName ?? (n.asset == nil ? "Built-in logo" : "Imported image")
        case .watermark: return
        case .preview: info = "Local preview"
        case .output:
            info = n.id == studio.graph.program ? (studio.sending ? "Publishing" : "Selected output") : "Standby"
        }
        (connected ? tint : muted).setFill()
        NSBezierPath(ovalIn: CGRect(x: p.x + 14, y: p.y + 147, width: 6, height: 6)).fill()
        label(
            connected || !n.video ? info : "No signal", at: CGPoint(x: p.x + 27, y: p.y + 142),
            width: 145, font: .systemFont(ofSize: 11, weight: .medium), color: muted)
        for (out, second) in [(false, false), (true, false), (false, true)] {
            if second && !n.kind.hasImageInput { continue }
            guard let signal = second ? Signal.image : (out ? n.outputType : n.inputType) else {
                continue
            }
            let center = wiring.port(n, out, second)
            let wire = signal.color
            let linked = out || (second ? n.imageInput : n.input) != nil
            let hot = hover.map { hypot($0.x - center.x, $0.y - center.y) < 15 } == true
            let r: CGFloat = hot ? 9 : 6
            let socket = NSBezierPath(
                ovalIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
            (linked || hot ? wire : NSColor(rgb: 0x1a1e24)).setFill()
            socket.fill()
            (linked ? NSColor(rgb: 0x101419) : wire).setStroke()
            socket.lineWidth = 2
            socket.stroke()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        hover = world(screen(event))
        needsDisplay = true
    }
    override func mouseExited(with event: NSEvent) {
        hover = nil
        needsDisplay = true
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = world(screen(event))
        selectedEdge = nil
        for out in [true, false] {
            if let n = hitPort(p, output: out) {
                drag = .connect(n, out, p)
                return
            }
        }
        if let n = hitNode(p) {
            studio.focus = n.id
            if event.clickCount == 2 {
                studio.expanded = true
                return
            }
            drag = .move(n.id, p, n.position)
        } else if let edge = hitWire(p) {
            selectedEdge = edge
            studio.focus = edge.node
        } else {
            drag = .pan(screen(event), offset)
        }
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        let s = screen(event)
        let p = world(s)
        hover = p
        switch drag {
        case .move(let id, let start, _):
            guard let n = studio.graph.node(id) else { break }
            drag = .move(id, start, CGPoint(x: n.position.x + p.x - start.x, y: n.position.y + p.y - start.y))
        case .pan(let start, let origin):
            automaticFit = false
            offset = CGPoint(x: origin.x + s.x - start.x, y: origin.y + s.y - start.y)
        case .connect(let id, let output, _): drag = .connect(id, output, p)
        case nil: break
        }
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        defer {
            drag = nil
            needsDisplay = true
        }
        let p = world(screen(event))
        switch drag {
        case .move(let id, _, let end):
            studio.change(id, render: false) { $0.position = end }
        case .connect(let id, let output, _):
            let dest: Socket
            if let socket = hitPort(p, output: !output) {
                dest = socket
            } else if let n = hitNode(p) {
                let image = output && n.kind.hasImageInput && studio.graph.node(id.node)?.outputType == .image
                dest = Socket(node: n.id, secondary: image)
            } else {
                return
            }
            guard dest.node != id.node else { return }
            let target = output ? dest : id
            studio.link(output ? id.node : dest.node, to: target.node, secondary: target.secondary)
        default: break
        }
    }
    override func magnify(with event: NSEvent) { scale(1 + event.magnification, around: screen(event)) }
    override func scrollWheel(with event: NSEvent) {
        let unit: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        if event.modifierFlags.contains(.command) {
            scale(exp(event.scrollingDeltaY * unit * 0.01), around: screen(event))
        } else {
            automaticFit = false
            offset.x += event.scrollingDeltaX * unit
            offset.y += event.scrollingDeltaY * unit
            needsDisplay = true
        }
    }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117:
            if let edge = selectedEdge {
                studio.link(nil, to: edge.node, secondary: edge.secondary)
                selectedEdge = nil
            } else if let id = studio.focus {
                studio.remove(id)
            }
        case 53:
            drag = nil
            selectedEdge = nil
            needsDisplay = true
        case 49: if studio.current != nil { studio.expanded = true }
        case 3: fit()
        default: super.keyDown(with: event)
        }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let p = world(screen(event))
        menuSecondary = false
        let menu = NSMenu()
        func item(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        if let node = hitNode(p) {
            menuID = node.id
            studio.focus = node.id
            item("Enlarge preview", #selector(enlarge))
            if node.kind != .camera { item("Duplicate", #selector(clone)) }
            if node.input != nil { item("Disconnect input", #selector(unlink)) }
            if node.imageInput != nil { item("Disconnect image", #selector(unlinkImage)) }
            item("Delete node", #selector(deleteNode))
        } else if let edge = hitWire(p) {
            menuID = edge.node
            menuSecondary = edge.secondary
            let signal = studio.graph.signal(at: edge)
            let tools: [NodeKind] = [
                .mirror, .flipVertical, .cropZoom, .colorCorrection, .backgroundBlur, .replaceBackground,
                .overlay, .countdown, .watermark, .record, .snapshot,
            ]
            for kind in tools where kind.canInsert(on: signal) {
                let verb = kind.isFileOutput ? "Branch to" : "Insert"
                let entry = menu.addItem(
                    withTitle: "\(verb) \(kind.title)", action: #selector(insertTool(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = kind
            }
            item("Disconnect", #selector(unlink))
        } else {
            item("Fit workflow", #selector(refit))
            item("Auto arrange", #selector(arrangeGraph))
        }
        return menu
    }
    @objc private func enlarge() { studio.expanded = true }
    @objc private func clone() {
        if let n = studio.graph.node(menuID) {
            studio.add(n.kind, at: CGPoint(x: n.position.x, y: n.position.y + 204), copying: n)
            fit()
        }
    }
    @objc private func refit() { fit() }
    @objc private func arrangeGraph() { studio.arrange() }
    @objc private func unlink() { if let id = menuID { studio.link(nil, to: id, secondary: menuSecondary) } }
    @objc private func unlinkImage() { if let id = menuID { studio.link(nil, to: id, secondary: true) } }
    @objc private func deleteNode() { if let id = menuID { studio.remove(id) } }
    @objc private func insertTool(_ sender: NSMenuItem) {
        guard let id = menuID, let kind = sender.representedObject as? NodeKind else { return }
        studio.add(kind, at: .zero, into: Socket(node: id, secondary: menuSecondary))
    }
    func dragTool(_ kind: NodeKind, at location: CGPoint, finish: Bool) {
        let p = convert(location, from: nil)
        defer { needsDisplay = true }
        guard bounds.contains(p) else {
            dropPoint = nil
            dropEdge = nil
            return
        }
        let point = world(p)
        dropPoint = point
        dropEdge = nil
        if hitNode(point) == nil, let edge = hitWire(point), kind.canInsert(on: studio.graph.signal(at: edge)) {
            dropEdge = edge
        }
        if finish {
            let placement = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
            studio.add(kind, at: placement, into: dropEdge)
            dropPoint = nil
            dropEdge = nil
            window?.makeFirstResponder(self)
        }
    }
}

/// The palette and canvas share one window. Use window coordinates throughout a drag,
/// including when the cursor leaves the palette or crosses a scrolled toolbox.
struct ToolHandle: NSViewRepresentable {
    let kind: NodeKind
    let viewport: Viewport
    let studio: Studio
    func makeNSView(context: Context) -> Handle {
        let handle = Handle()
        handle.kind = kind
        handle.viewport = viewport
        handle.studio = studio
        return handle
    }
    func updateNSView(_ nsView: Handle, context: Context) {}
    final class Handle: NSView {
        var kind = NodeKind.camera
        weak var viewport: Viewport?
        weak var studio: Studio?
        private var start = CGPoint.zero
        private var moved = false
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            start = event.locationInWindow
            moved = false
        }
        override func mouseDragged(with event: NSEvent) {
            let p = event.locationInWindow
            if hypot(start.x - p.x, start.y - p.y) > 3 { moved = true }
            if moved { viewport?.view?.dragTool(kind, at: p, finish: false) }
        }
        override func mouseUp(with event: NSEvent) {
            if moved {
                viewport?.view?.dragTool(kind, at: event.locationInWindow, finish: true)
            } else {
                studio?.quickAdd(kind)
            }
        }
    }
}
