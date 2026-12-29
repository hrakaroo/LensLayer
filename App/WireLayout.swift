import AppKit

/// Canvas geometry only. Socket.secondary always means the purple input, regardless of its height.
struct WireLayout {
    static let size = CGSize(width: 184, height: 170)

    struct Card: Equatable {
        let id: UUID
        let origin: CGPoint
        let input: UUID?
        let image: UUID?
        let output: Signal?
        let hasImageInput: Bool

        init(_ node: Node, at point: CGPoint? = nil) {
            id = node.id
            origin = point ?? node.position
            input = node.input
            image = node.imageInput
            output = node.outputType
            hasImageInput = node.kind.hasImageInput
        }
        var box: CGRect { CGRect(origin: origin, size: WireLayout.size) }
        var outlet: CGPoint { CGPoint(x: box.maxX, y: origin.y + 86) }
        func inlet(secondary: Bool, imageFirst: Bool) -> CGPoint {
            let offset: CGFloat = hasImageInput ? (secondary == imageFirst ? 54 : 122) : 86
            return CGPoint(x: origin.x, y: origin.y + offset)
        }
    }

    let cards: [Card]
    private let byID: [UUID: Card]
    private var imageFirst = Set<UUID>()
    private(set) var wires = [Wire]()

    init(_ cards: [Card]) {
        self.cards = cards
        byID = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
        for card in cards {
            let video = card.input.flatMap { byID[$0] }
            let image = card.image.flatMap { byID[$0] }
            func incoming(_ reversed: Bool) -> [Wire] {
                [video, image].enumerated().compactMap { index, source in
                    guard let source, let type = source.output else { return nil }
                    let socket = Socket(node: card.id, secondary: index == 1)
                    let end = card.inlet(secondary: socket.secondary, imageFirst: reversed)
                    return Wire(source.id, socket, type, source.outlet, end)
                }
            }
            // Try the natural vertical order first. Unequal cable lengths can put the nearer
            // source on the other side of the longer curve by the time they reach the card.
            var reversed = false
            if let video, let image { reversed = image.outlet.y < video.outlet.y }
            var pair = incoming(reversed)
            if pair.count == 2 && pair[0].crosses(pair[1]) {
                let other = incoming(!reversed)
                if !other[0].crosses(other[1]) {
                    reversed.toggle()
                    pair = other
                }
            }
            if reversed { imageFirst.insert(card.id) }
            wires.append(contentsOf: pair)
        }
        avoidObstacles()
    }

    func port(_ node: Node, _ output: Bool, _ secondary: Bool = false) -> CGPoint {
        let card = byID[node.id] ?? Card(node)
        return output ? card.outlet : card.inlet(secondary: secondary, imageFirst: imageFirst.contains(card.id))
    }

    func hitPort(_ p: CGPoint, output: Bool, layers: [Node], zoom: CGFloat) -> Socket? {
        for n in layers.reversed() where output ? n.kind.hasOutput : n.kind.hasInput {
            for second in (!output && n.kind.hasImageInput ? [false, true] : [false]) {
                let q = port(n, output, second)
                if hypot(p.x - q.x, p.y - q.y) <= min(31, max(15, 12 / zoom)) {
                    return Socket(node: n.id, secondary: second)
                }
            }
        }
        return nil
    }

    func hitWire(_ point: CGPoint, zoom: CGFloat) -> Socket? {
        for wire in wires.reversed() where wire.bounds.insetBy(dx: -10 / zoom, dy: -10 / zoom).contains(point) {
            if wire.path.cgPath.copy(
                strokingWithWidth: 18 / zoom, lineCap: .round, lineJoin: .round, miterLimit: 1
            )
            .contains(point) {
                return wire.socket
            }
        }
        return nil
    }

    /// Prefer the normal curve. Try moving longer wires first, keeping short links in place.
    /// Require a clear alternative so that fixing a crossing never creates one elsewhere.
    private mutating func avoidObstacles() {
        let order = wires.indices.sorted { wires[$0].span > wires[$1].span }
        for index in order {
            let wire = wires[index]
            guard wire.span > Self.size.width / 2 else { continue }
            let obstacles = cards.filter { wire.hits($0) }
            // A few nearby alternatives suffice. Stop searching as soon as a lane is blocked.
            let crossings = wires.lazy.filter { wire.crosses($0) }.prefix(3)
            var lanes = [CGFloat]()
            if let first = obstacles.first {
                let area = obstacles.dropFirst().reduce(first.box) { $0.union($1.box) }
                lanes += [area.minY - 20, area.maxY + 20]
            }
            for other in crossings {
                lanes += [other.bounds.minY - 24, other.bounds.maxY + 24]
            }
            if lanes.isEmpty { continue }
            lanes += [wire.start.y, wire.end.y]
            let minY = min(wire.start.y, wire.end.y)
            let maxY = max(wire.start.y, wire.end.y)
            var tried = Set<CGFloat>()
            for lane in lanes.sorted(by: { abs($0 - wire.bounds.midY) < abs($1 - wire.bounds.midY) }) {
                guard lane >= minY - Self.size.height - 26, lane <= maxY + Self.size.height + 26,
                    tried.insert(lane).inserted
                else { continue }
                let candidate = Wire(wire.source, wire.socket, wire.signal, wire.start, wire.end, lane: lane)
                if cards.contains(where: { candidate.hits($0) }) { continue }
                if wires.contains(where: { candidate.crosses($0) }) { continue }
                wires[index] = candidate
                break
            }
        }
    }

    struct Wire {
        let source: UUID
        let socket: Socket
        let signal: Signal
        let start: CGPoint
        let end: CGPoint
        let path: NSBezierPath
        let bounds: CGRect
        let detour: Bool
        private let segments: [Segment]
        var span: CGFloat { end.x - start.x }

        init(_ source: UUID, _ socket: Socket, _ signal: Signal, _ a: CGPoint, _ b: CGPoint, lane: CGFloat? = nil)
        {
            self.source = source
            self.socket = socket
            self.signal = signal
            start = a
            end = b
            detour = lane != nil
            let path = WireLayout.curve(a, b, lane: lane)
            self.path = path
            bounds = path.bounds.insetBy(dx: -1, dy: -1)
            // Flatten only during a geometry change. Drawing and pointer events use the exact same Bézier.
            path.flatness = 1
            var lines = [Segment]()
            var last = a
            path.flattened.cgPath.applyWithBlock { element in
                guard element.pointee.type == .addLineToPoint else { return }
                let p = element.pointee.points[0]
                lines.append(Segment(a: last, b: p))
                last = p
            }
            segments = lines
        }

        func crosses(_ other: Wire) -> Bool {
            guard source != other.source, socket != other.socket, bounds.intersects(other.bounds) else {
                return false
            }
            return segments.contains { line in other.segments.contains { line.crosses($0) } }
        }

        func hits(_ card: Card) -> Bool {
            guard card.id != source && card.id != socket.node else { return false }
            let expanded = card.box.insetBy(dx: -7, dy: -7)
            return bounds.intersects(expanded) && segments.contains { $0.hits(expanded) }
        }
    }

    static func curve(_ a: CGPoint, _ b: CGPoint, lane: CGFloat? = nil) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: a)
        func bend(to point: CGPoint, by length: CGFloat) {
            path.curve(
                to: point, controlPoint1: CGPoint(x: path.currentPoint.x + length, y: path.currentPoint.y),
                controlPoint2: CGPoint(x: point.x - length, y: point.y))
        }
        if let lane {
            let ramp = min(52, (b.x - a.x) * 0.42)
            bend(to: CGPoint(x: a.x + ramp, y: lane), by: ramp * 0.54)
            path.line(to: CGPoint(x: b.x - ramp, y: lane))
            bend(to: b, by: ramp * 0.54)
        } else {
            bend(to: b, by: max(36, abs(b.x - a.x) * 0.45))
        }
        return path
    }

    private struct Segment {
        let a: CGPoint
        let b: CGPoint
        func side(_ p: CGPoint) -> CGFloat { (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) }

        func crosses(_ other: Segment) -> Bool {
            guard max(a.x, b.x) >= min(other.a.x, other.b.x), max(other.a.x, other.b.x) >= min(a.x, b.x),
                max(a.y, b.y) >= min(other.a.y, other.b.y), max(other.a.y, other.b.y) >= min(a.y, b.y)
            else { return false }
            return side(other.a) * side(other.b) <= 0 && other.side(a) * other.side(b) <= 0
        }

        func hits(_ rect: CGRect) -> Bool {
            guard max(a.x, b.x) >= rect.minX, min(a.x, b.x) <= rect.maxX,
                max(a.y, b.y) >= rect.minY, min(a.y, b.y) <= rect.maxY
            else { return false }
            let reach = abs(b.x - a.x) * rect.height / 2 + abs(b.y - a.y) * rect.width / 2
            return abs(side(CGPoint(x: rect.midX, y: rect.midY))) <= reach
        }
    }
}
