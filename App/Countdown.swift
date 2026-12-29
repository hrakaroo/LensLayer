import AppKit

/// Only the preset belongs in workflow JSON. A running talk is local to the open workflow.
struct CountdownSettings: Codable, Equatable {
    var duration = 300
    var yellow = 60
    var red = 0

    var valid: Bool {
        (2...5999).contains(duration) && red >= 0 && red < yellow && yellow < duration
    }

    static func label(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    static func parse(_ text: String) -> Int? {
        let fields = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(fields.count),
            fields.allSatisfy({ (1...2).contains($0.count) && $0.allSatisfy(\.isNumber) }),
            let minutes = Int(fields[0])
        else { return nil }
        if fields.count == 1 { return minutes * 60 }
        guard let seconds = Int(fields[1]), seconds < 60 else { return nil }
        return minutes * 60 + seconds
    }
}

enum CountdownColor {
    case green, yellow, red
    var ink: NSColor {
        switch self {
        case .green: return NSColor(srgbRed: 0.30, green: 0.95, blue: 0.65, alpha: 1)
        case .yellow: return NSColor(srgbRed: 1, green: 0.83, blue: 0.26, alpha: 1)
        case .red: return NSColor(srgbRed: 1, green: 0.36, blue: 0.37, alpha: 1)
        }
    }
}

struct Countdown {
    enum Phase: String {
        case ready = "Ready"
        case running = "Running"
        case paused = "Paused"
        case finished = "Time’s up"
    }
    enum Action { case start, pause, reset }
    typealias Instant = ContinuousClock.Instant

    let preset: CountdownSettings
    private(set) var phase = Phase.ready
    private(set) var seconds: Int
    private var remaining: Duration
    private var deadline: Instant?

    init(_ preset: CountdownSettings) {
        self.preset = preset
        seconds = preset.duration
        remaining = .seconds(seconds)
    }

    var color: CountdownColor {
        if seconds <= preset.red { return .red }
        return seconds <= preset.yellow ? .yellow : .green
    }

    mutating func perform(_ action: Action, at now: Instant) {
        advance(to: now)
        switch action {
        case .start:
            guard phase != .running else { return }
            if phase == .finished { self = Countdown(preset) }
            phase = .running
            deadline = now.advanced(by: remaining)
        case .pause:
            guard phase == .running else { return }
            phase = .paused
            deadline = nil
        case .reset: self = Countdown(preset)
        }
    }

    // Recompute from a monotonic deadline so delayed callbacks never lengthen a talk.
    mutating func advance(to now: Instant) {
        guard let deadline else { return }
        remaining = max(.zero, now.duration(to: deadline))
        let parts = remaining.components
        seconds = Int(parts.seconds) + (parts.attoseconds > 0 ? 1 : 0)
        if seconds == 0 {
            self.deadline = nil
            phase = .finished
        }
    }

    var nextTick: Instant? { deadline?.advanced(by: .seconds(1 - seconds)) }

    func badge() -> CGImage {
        let size = CGSize(width: 416, height: 160)
        return Samples.draw(size) {
            NSColor(srgbRed: 0.035, green: 0.05, blue: 0.07, alpha: 0.88).setFill()
            NSBezierPath(roundedRect: CGRect(origin: .zero, size: size), xRadius: 30, yRadius: 30).fill()
            let text = CountdownSettings.label(seconds) as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 124, weight: .bold),
                .foregroundColor: color.ink,
            ]
            let box = text.size(withAttributes: attrs)
            text.draw(
                at: CGPoint(x: (size.width - box.width) / 2, y: (size.height - box.height) / 2),
                withAttributes: attrs)
        }
    }
}

/// The inspector, the optional panel and the video compositor share this main-thread state.
final class Countdowns {
    private var workflow: UUID?
    private var clocks = [UUID: Countdown]()
    private(set) var images = [UUID: CGImage]()
    private var wake: Timer?
    var changed: (() -> Void)?

    subscript(id: UUID) -> Countdown? { clocks[id] }

    func clear() {
        wake?.invalidate()
        wake = nil
        clocks.removeAll()
        images.removeAll()
        workflow = nil
    }

    func sync(_ graph: Workflow) {
        if graph.id != workflow {
            clear()
            workflow = graph.id
        }
        let sources = graph.nodes.filter { $0.kind == .countdown }
        let keep = Set(sources.map(\.id))
        clocks = clocks.filter { keep.contains($0.key) }
        images = images.filter { keep.contains($0.key) }
        for node in sources where clocks[node.id]?.preset != node.preset {
            let value = Countdown(node.preset)
            clocks[node.id] = value
            images[node.id] = value.badge()
        }
        schedule()
    }

    func perform(_ action: Countdown.Action, on id: UUID) {
        guard var clock = clocks[id] else { return }
        let before = clock.seconds
        clock.perform(action, at: .now)
        clocks[id] = clock
        if before != clock.seconds { images[id] = clock.badge() }
        schedule()
        changed?()
    }

    private func schedule() {
        wake?.invalidate()
        wake = nil
        guard let next = clocks.values.compactMap(\.nextTick).min() else { return }
        let wait = ContinuousClock.now.duration(to: next).components
        let delay = Double(wait.seconds) + Double(wait.attoseconds) / 1e18
        let timer = Timer(fire: Date(timeIntervalSinceNow: max(0.001, delay)), interval: 0, repeats: false) {
            [weak self] _ in self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        wake = timer
    }

    private func tick() {
        let now = ContinuousClock.now
        var dirty = false
        for (id, var clock) in clocks where clock.phase == .running {
            let before = clock.seconds
            clock.advance(to: now)
            clocks[id] = clock
            if clock.seconds != before {
                images[id] = clock.badge()
                dirty = true
            }
        }
        schedule()
        if dirty { changed?() }
    }
}
