import Foundation

enum Signal: String, CaseIterable {
    case video = "Video"
    case json = "JSON"
    case value = "Value"
    case image = "Image"
}

struct Socket: Equatable {
    let node: UUID
    var secondary = false
}

enum NodeKind: String, Codable, CaseIterable, Identifiable {
    case camera, image, countdown, preview, output, http, file, sample, extract, text, overlay, mirror, flipVertical
    case backgroundBlur, replaceBackground, cropZoom, colorCorrection, record, snapshot
    // Palette shortcut and legacy decoding only. A live graph never contains this node.
    case watermark
    var id: Self { self }
    var title: String {
        switch self {
        case .cropZoom: return "Crop & Zoom"
        case .colorCorrection: return "Color Correction"
        case .record: return "Record to File"
        case .snapshot: return "Snapshot"
        case .camera: return "Camera"
        case .countdown: return "Countdown"
        case .image: return "Image"
        case .watermark: return "Watermark"
        case .preview: return "Preview"
        case .output: return "Video Out"
        case .http: return "HTTP Request"
        case .file: return "JSON File"
        case .sample: return "Static JSON"
        case .extract: return "JSON Extract"
        case .text: return "Text"
        case .overlay: return "Overlay"
        case .mirror: return "Mirror"
        case .flipVertical: return "Flip Vertical"
        case .backgroundBlur: return "Blur"
        case .replaceBackground: return "Wallpaper"
        }
    }
    // Also keep the old defaults searchable in the toolbox.
    var previousTitle: String? {
        switch self {
        case .image: return "Image Source"
        case .backgroundBlur: return "Background Blur"
        case .replaceBackground: return "Replace Background"
        default: return nil
        }
    }
    var inputType: Signal? {
        switch self {
        case .watermark, .overlay, .mirror, .flipVertical, .preview, .output, .backgroundBlur, .replaceBackground,
            .cropZoom, .colorCorrection, .record, .snapshot:
            return .video
        case .extract: return .json
        case .text: return .value
        default: return nil
        }
    }
    var outputType: Signal? {
        switch self {
        case .camera, .overlay, .mirror, .flipVertical, .backgroundBlur, .replaceBackground, .cropZoom, .colorCorrection:
            return .video
        case .http, .file, .sample: return .json
        case .extract: return .value
        case .image, .text, .countdown: return .image
        default: return nil
        }
    }
    var hasInput: Bool { inputType != nil }
    var hasOutput: Bool { outputType != nil }
    var isTransform: Bool { self == .mirror || self == .flipVertical }
    var isAdjustment: Bool { self == .cropZoom || self == .colorCorrection }
    var isFileOutput: Bool { self == .record || self == .snapshot }
    var introducedIn12: Bool { isBackground || isAdjustment || isFileOutput }
    var isBackground: Bool { self == .backgroundBlur || self == .replaceBackground }
    var hasImageInput: Bool { self == .overlay || self == .replaceBackground }
    func canInsert(on signal: Signal?) -> Bool {
        if isTransform { return signal == .video || signal == .image }
        return signal == .video
            && (isAdjustment || isFileOutput || isBackground || self == .watermark || self == .overlay || self == .countdown)
    }
    var polling: Bool { self == .http || self == .file }
}

struct Node: Identifiable, Codable, Equatable {
    let id: UUID
    fileprivate(set) var kind: NodeKind
    var name: String
    var position: CGPoint
    var input: UUID?
    var imageInput: UUID?
    var settings: FeedSettings?
    var options: FeedSettings {
        get { settings ?? FeedSettings() }
        set { settings = newValue }
    }
    var countdown: CountdownSettings?
    var preset: CountdownSettings { countdown ?? CountdownSettings() }
    var mark = Mark()
    var asset: UUID?
    var imageName: String?
    var folder: OutputFolder?
    var crop: CropSettings?
    var framing: CropSettings {
        get { crop ?? CropSettings() }
        set { crop = newValue }
    }
    var color: ColorSettings?
    var correction: ColorSettings {
        get { color ?? ColorSettings() }
        set { color = newValue }
    }
    var background: BackgroundSettings?
    var effect: BackgroundSettings {
        get { background ?? BackgroundSettings() }
        set { background = newValue }
    }

    // Defaults keep existing workflows readable. A transform has one pair of matching ports.
    var transform: TransformSettings?
    var transformsImage: Bool { kind.isTransform && transform?.image == true }
    var enabled: Bool {
        switch kind {
        case .cropZoom: return framing.enabled
        case .colorCorrection: return correction.enabled
        case .backgroundBlur, .replaceBackground: return effect.enabled
        default: return transform?.enabled ?? true
        }
    }
    var inputType: Signal? { transformsImage ? .image : kind.inputType }
    var outputType: Signal? { transformsImage ? .image : kind.outputType }
    var video: Bool { kind == .camera || inputType == .video }

    init(_ kind: NodeKind, at position: CGPoint, from input: UUID? = nil) {
        id = UUID()
        self.kind = kind
        name = kind.title
        self.position = position
        self.input = input
        if kind == .overlay { mark = Mark(x: 0.04, y: 0.94, size: 0.34, opacity: 1, softness: 0) }
    }
    var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.title : name }
}

struct TransformSettings: Codable, Equatable {
    var image = false
    var enabled = true
}

struct CropSettings: Codable, Equatable {
    var enabled = true
    var zoom = 1.0
    var x = 0.5
    var y = 0.5
    var valid: Bool { (1...4).contains(zoom) && (0...1).contains(x) && (0...1).contains(y) }
}

struct ColorSettings: Codable, Equatable {
    var enabled = true
    var brightness = 0.0
    var contrast = 1.0
    var saturation = 1.0
    var warmth = 0.0
    var valid: Bool {
        (-0.5...0.5).contains(brightness) && (0...2).contains(contrast)
            && (0...2).contains(saturation) && (-1...1).contains(warmth)
    }
}

struct OutputFolder: Codable, Equatable {
    let name: String
    let bookmark: Data
}

struct BackgroundSettings: Codable, Equatable {
    enum Quality: String, Codable, CaseIterable { case fast, balanced, accurate }
    var enabled = true
    var blur = 18.0
    var edge = 0.0
    var feather = 2.0
    var smoothing = 0.2
    var quality = Quality.balanced

    var valid: Bool {
        (0...40).contains(blur) && (-12...12).contains(edge)
            && (0...12).contains(feather) && (0...1).contains(smoothing)
    }
}

enum GraphError: String, LocalizedError {
    case cycle = "This connection would create a loop."
    case port = "Connect matching ports. Video is blue, JSON is green, values are lime and images are purple."
    case duplicate = "There is already a camera source. Drag from its output to branch the feed."
    case damaged = "The saved workflow could not be validated."
    case limit = "This workflow can hold up to 128 nodes. Adding a source with an Overlay needs two free slots."
    var errorDescription: String? { rawValue }
}

/// Each input owns one incoming edge. Any number of inputs can reference the same source.
struct Workflow: Codable, Identifiable, Equatable {
    // A full 64-node v1 graph can double in size when its watermarks are expanded.
    static let capacity = 128
    let id: UUID
    var name: String
    var nodes: [Node]
    var program: UUID?
    var cameraID: String?

    init(name: String, nodes: [Node] = []) {
        self.id = UUID()
        self.name = name
        self.nodes = nodes
        program = nodes.first { $0.kind == .output }?.id
    }
    static func starter(mark: Mark = Mark(), asset: UUID? = nil) -> Workflow {
        let camera = Node(.camera, at: .zero)
        var source = Node(.image, at: CGPoint(x: 0, y: 224))
        source.asset = asset
        var overlay = Node(.overlay, at: CGPoint(x: 244, y: 0), from: camera.id)
        overlay.mark = mark
        overlay.imageInput = source.id
        let output = Node(.output, at: CGPoint(x: 488, y: 0), from: overlay.id)
        return Workflow(name: "My studio", nodes: [camera, overlay, output, source])
    }
    static func example(name: String) -> Workflow {
        var flow = starter()
        flow.name = name
        flow.nodes[2].name = "One watermark"
        var second = Node(.overlay, at: .zero, from: flow.nodes[1].id)
        second.name = "Overlay 2"
        second.mark = Mark(x: 0.04)
        second.imageInput = flow.nodes[1].imageInput
        var both = Node(.output, at: .zero, from: second.id)
        both.name = "Two watermarks"
        flow.nodes.append(contentsOf: [second, both])
        flow.arrange()
        return flow
    }
    static func dataExample(name: String) -> Workflow {
        let camera = Node(.camera, at: .zero)
        let source = Node(.sample, at: .zero)
        let extract = Node(.extract, at: .zero, from: source.id)
        var label = Node(.text, at: .zero, from: extract.id)
        label.options.template = "ACME  ${{value}}"
        var overlay = Node(.overlay, at: .zero, from: camera.id)
        overlay.imageInput = label.id
        let output = Node(.output, at: .zero, from: overlay.id)
        var g = Workflow(name: name, nodes: [camera, overlay, output, source, extract, label])
        g.arrange()
        return g
    }
    func copy(named name: String) -> Workflow {
        // IDs are scoped to the workflow. Assets are immutable and safe to share.
        var copy = Workflow(name: name, nodes: nodes)
        copy.program = program
        copy.cameraID = cameraID
        return copy
    }
    func node(_ id: UUID?) -> Node? { nodes.first { $0.id == id } }
    var outputs: [Node] { nodes.filter { $0.kind == .output } }

    func path(to id: UUID?) -> [UUID]? {
        var cursor = node(id)
        var chain: [UUID] = []
        while let current = cursor, !chain.contains(current.id) {
            chain.append(current.id)
            if current.kind == .camera { return chain.reversed() }
            cursor = node(current.input)
        }
        return nil
    }

    func signal(at socket: Socket) -> Signal? {
        guard let n = node(socket.node) else { return nil }
        if socket.secondary { return n.kind.hasImageInput ? .image : nil }
        return n.inputType
    }

    func imagePath(to id: UUID?) -> [UUID] {
        var path = [UUID]()
        var current = node(id)
        while let n = current, n.outputType == .image, !path.contains(n.id) {
            path.append(n.id)
            current = n.transformsImage ? node(n.input) : nil
        }
        return path.reversed()
    }
    func receivers(of id: UUID) -> [Node] {
        nodes.filter { $0.imageInput == id || $0.input == id }
    }

    // Rewiring an on-air graphic is a routing change. Refreshing its pixels is a live edit.
    var publishingRoute: [UUID]? { route(to: program) }
    func route(to destination: UUID?) -> [UUID]? {
        path(to: destination)?.flatMap { id in [id] + imagePath(to: node(id)?.imageInput) }
    }

    func checkLink(_ source: UUID, to target: UUID, secondary: Bool = false) throws {
        guard let type = node(source)?.outputType, signal(at: Socket(node: target, secondary: secondary)) == type
        else { throw GraphError.port }
        var cursor: UUID? = source
        var seen: Set<UUID> = [target]
        while let id = cursor {
            guard seen.insert(id).inserted else { throw GraphError.cycle }
            cursor = node(id)?.input
        }
    }
    mutating func link(_ source: UUID?, to target: UUID, secondary: Bool = false) throws {
        if let source { try checkLink(source, to: target, secondary: secondary) }
        guard let index = nodes.firstIndex(where: { $0.id == target }) else { throw GraphError.port }
        if secondary { nodes[index].imageInput = source } else { nodes[index].input = source }
    }
    private func nextTitle(_ kind: NodeKind) -> String {
        if !nodes.contains(where: { $0.title == kind.title }) { return kind.title }
        var number = 2
        while nodes.contains(where: { $0.title == "\(kind.title) \(number)" }) { number += 1 }
        return "\(kind.title) \(number)"
    }
    // Preserve hand-placed nodes. Place each new image just below and left of its first consumer.
    private func sourcePosition(for point: CGPoint, occupied: [CGPoint]) -> CGPoint {
        var candidate = CGPoint(x: point.x - 244, y: point.y + 224)
        while occupied.contains(where: { abs($0.x - candidate.x) < 204 && abs($0.y - candidate.y) < 190 }) {
            candidate.y += 224
        }
        return candidate
    }

    private mutating func attachImage(to index: Int, asset: UUID?) {
        let position = sourcePosition(for: nodes[index].position, occupied: nodes.map(\.position))
        var source = Node(.image, at: position)
        source.name = nextTitle(.image)
        source.asset = asset
        nodes[index].imageInput = source.id
        nodes.append(source)
    }

    fileprivate mutating func upgradeDefaultTitles() {
        for index in nodes.indices {
            let node = nodes[index]
            guard let old = node.kind.previousTitle, node.name.hasPrefix(old) else { continue }
            let suffix = node.name.dropFirst(old.count)
            if !suffix.isEmpty {
                // Only nextTitle's exact numbered form counts as a default.
                guard let number = Int(suffix.dropFirst()), (2...Self.capacity).contains(number),
                    suffix == " \(number)" else { continue }
            }
            let title = node.kind.title + suffix
            nodes[index].name = nodes.contains { $0.title == title } ? nextTitle(node.kind) : title
        }
    }

    fileprivate mutating func upgradeWatermarks() throws {
        guard nodes.count <= 64, nodes.allSatisfy({ abs($0.position.x) < 1e8 && abs($0.position.y) < 1e8 }) else {
            throw GraphError.damaged
        }
        for index in nodes.indices where nodes[index].kind == .watermark {
            guard nodes[index].imageInput == nil else { throw GraphError.damaged }
            let old = nodes[index]
            nodes[index].kind = .overlay
            nodes[index].asset = nil
            if old.name == "Watermark"
                || old.name.range(of: #"^Watermark [0-9]+$"#, options: .regularExpression) != nil
            {
                nodes[index].name = nextTitle(.overlay)
            }
            attachImage(to: index, asset: old.asset)
        }
    }

    mutating func add(_ tool: NodeKind, at point: CGPoint, into edge: Socket? = nil, copying other: Node? = nil)
        throws -> UUID
    {
        // On a wire, insert an Overlay and select its new timer. Empty canvas drops
        // create only a purple source, suitable for an existing Overlay or local use.
        if tool == .countdown, let edge {
            guard nodes.count + 2 <= Self.capacity else { throw GraphError.limit }
            _ = try add(.overlay, at: point, into: edge)
            let index = nodes.count - 1
            let position = sourcePosition(for: point, occupied: nodes.map(\.position))
            let timer = try add(.countdown, at: position)
            nodes[index].imageInput = timer
            nodes[index].mark = Self.timerMark
            return timer
        }
        let shortcut = tool == .watermark
        let kind: NodeKind = shortcut ? .overlay : tool
        guard nodes.count + (shortcut ? 2 : 1) <= Self.capacity else { throw GraphError.limit }
        if kind == .camera && nodes.contains(where: { $0.kind == .camera }) { throw GraphError.duplicate }
        var new = Node(kind, at: point)
        new.name = nextTitle(kind)
        if kind.isTransform { new.transform = TransformSettings() }
        if shortcut {
            let count = nodes.filter { $0.kind == .image }.count
            new.mark = Mark(x: count % 2 == 1 ? 0.04 : 0.96, y: count % 4 >= 2 ? 0.06 : 0.94)
        }
        if let other {
            new.transform = other.transform
            new.background = other.background
            new.crop = other.crop
            new.color = other.color
            new.folder = other.folder
            new.settings = other.settings
            new.countdown = other.countdown
            new.imageInput = other.imageInput
            new.mark = other.mark
            new.asset = other.asset
            new.imageName = other.imageName
            new.input = other.input
            new.name = other.title + " copy"
        }
        if let edge {
            let type = signal(at: edge)
            guard kind.canInsert(on: type), let idx = nodes.firstIndex(where: { $0.id == edge.node })
            else { throw GraphError.port }
            new.transform?.image = type == .image
            if kind.isFileOutput {
                // Tap the source of the wire without changing the original route.
                guard let source = nodes[idx].input else { throw GraphError.port }
                new.input = source
            } else if edge.secondary {
                new.input = nodes[idx].imageInput
                nodes[idx].imageInput = new.id
            } else {
                new.input = nodes[idx].input
                nodes[idx].input = new.id
            }
        }
        nodes.append(new)
        if shortcut { attachImage(to: nodes.count - 1, asset: nil) }
        if kind == .output && program == nil { program = new.id }
        return new.id
    }
    private static let timerMark = Mark(x: 0.965, y: 0.055, size: 0.16, opacity: 1, softness: 0)

    mutating func quickAdd(_ kind: NodeKind, selected: UUID?) throws -> UUID {
        let current = node(selected)
        if kind == .countdown, let current, current.kind == .overlay, current.imageInput == nil {
            let id = try add(kind, at: .zero)
            try link(id, to: current.id, secondary: true)
            arrange()
            return id
        }
        let source = current?.kind.hasOutput == true ? current?.id : current?.input
        let type = node(source)?.outputType
        var edge: Socket?
        // Keep graphics sharp by default. A wire drop still chooses an exact edge.
        if kind.isBackground || (kind.isAdjustment && current?.kind.hasOutput != true),
            let route = path(to: selected) ?? path(to: program),
            let overlay = route.first(where: { node($0)?.kind == .overlay })
        {
            edge = Socket(node: overlay)
        } else if kind.isTransform, type == .image, let source {
            // In a fork, prefer the branch feeding the selected output.
            let targets = receivers(of: source)
            let route = Set(publishingRoute ?? [])
            if let target = targets.first(where: { route.contains($0.id) }) ?? targets.first {
                edge = Socket(node: target.id, secondary: target.kind.hasImageInput)
            }
        } else if !kind.isFileOutput, kind.canInsert(on: .video) {
            if let current, !current.kind.hasOutput {
                edge = Socket(node: current.id)
            } else if type == .video {
                let next =
                    path(to: program)?.first { node($0)?.input == source }
                    ?? nodes.first(where: { $0.input == source && $0.kind == .output })?.id
                    ?? nodes.first(where: { $0.input == source && $0.inputType == .video })?.id
                if let next { edge = Socket(node: next) }
            } else if let program,
                ((kind.isTransform || kind.isAdjustment) && current == nil) || type == .image
                || kind == .watermark || kind == .countdown || kind.isBackground
            {
                edge = Socket(node: program)
            }
        }
        let new = try add(kind, at: .zero, into: edge)
        if kind.isTransform, type == .image, edge == nil, let source {
            nodes[nodes.count - 1].transform?.image = true
            try link(source, to: new)
        } else if kind == .overlay, type == .image, let source {
            try link(source, to: new, secondary: true)
        } else if kind == .image, let current, current.kind.hasImageInput, current.imageInput == nil {
            try link(new, to: current.id, secondary: true)
        } else if kind.isFileOutput, current == nil, let parent = node(program)?.input {
            try link(parent, to: new)
        } else if kind.hasInput, edge == nil, let source, kind.inputType == type {
            try link(source, to: new)
        }
        arrange()
        return new
    }

    mutating func remove(_ id: UUID) {
        nodes.removeAll { $0.id == id }
        for i in nodes.indices where nodes[i].input == id { nodes[i].input = nil }
        for i in nodes.indices where nodes[i].imageInput == id { nodes[i].imageInput = nil }
        if program == id { program = outputs.first?.id }
    }
    mutating func arrange() {
        var row = 0
        let children = Dictionary(grouping: nodes.compactMap { n in n.input.map { ($0, n.id) } }, by: { $0.0 })
        func place(_ id: UUID, _ column: Int) -> Double {
            let ys = (children[id] ?? []).map { place($0.1, column + 1) }
            let y: Double
            if let first = ys.first, let last = ys.last {
                y = (first + last) * 0.5
            } else {
                y = Double(row) * 224
                row += 1
            }
            if let index = nodes.firstIndex(where: { $0.id == id }) {
                nodes[index].position = CGPoint(x: Double(column) * 244, y: y)
            }
            return y
        }
        let standaloneImages = Set(nodes.filter {
            ($0.kind == .image || $0.kind == .countdown) && children[$0.id] == nil
        }.map(\.id))
        let roots = nodes.filter { $0.input == nil && !standaloneImages.contains($0.id) }
        for root in roots where root.video { _ = place(root.id, 0) }
        for root in roots where !root.video {
            _ = place(root.id, root.kind == .text ? 2 : (root.kind == .extract ? 1 : 0))
        }
        // Leave a full column between the last graphic and its consumer, even for chains of flips.
        var shift: CGFloat = 0
        for overlay in nodes where overlay.kind.hasImageInput {
            if let image = node(overlay.imageInput), !standaloneImages.contains(image.id) {
                shift = max(shift, image.position.x + 244 - overlay.position.x)
            }
        }
        for index in nodes.indices where nodes[index].video { nodes[index].position.x += shift }
        var occupied = nodes.filter { !standaloneImages.contains($0.id) }.map(\.position)
        for index in nodes.indices where standaloneImages.contains(nodes[index].id) {
            let id = nodes[index].id
            let receivers = nodes.filter { $0.imageInput == id }
            let anchor = receivers.min { $0.position.x < $1.position.x }?.position ?? CGPoint(x: 244, y: -224)
            let point = sourcePosition(for: anchor, occupied: occupied)
            nodes[index].position = point
            occupied.append(point)
        }
    }

    func validate() throws {
        guard nodes.count <= Self.capacity, Set(nodes.map(\.id)).count == nodes.count,
            nodes.filter({ $0.kind == .camera }).count <= 1,
            (outputs.isEmpty && program == nil) || node(program)?.kind == .output
        else { throw GraphError.damaged }
        for n in nodes {
            guard n.kind != .watermark, n.kind == .image || n.kind == .replaceBackground || n.asset == nil,
                n.kind.isBackground ? n.effect.valid : n.background == nil,
                n.kind.isTransform || n.transform == nil,
                n.kind == .cropZoom ? n.framing.valid : n.crop == nil,
                n.kind == .colorCorrection ? n.correction.valid : n.color == nil,
                n.kind.isFileOutput || n.folder == nil,
                n.kind == .countdown ? n.preset.valid : n.countdown == nil
            else { throw GraphError.damaged }
            if let input = n.input { try checkLink(input, to: n.id) }
            if let image = n.imageInput { try checkLink(image, to: n.id, secondary: true) }
            guard (1...86400).contains(n.options.interval) else { throw GraphError.damaged }
            let m = n.mark
            guard (0...1).contains(m.x), (0...1).contains(m.y), (0.05...0.8).contains(m.size),
                (0...1).contains(m.opacity), (0...4).contains(m.softness),
                abs(n.position.x) < 1e8, abs(n.position.y) < 1e8
            else { throw GraphError.damaged }
        }
    }
}

struct Library: Codable, Equatable {
    var version = 2
    // Older libraries omit this field. A later manual rename to an old title must survive a reload.
    fileprivate var usesShortTitles: Bool? = true
    var workflows: [Workflow]
    var current: UUID
    init(_ workflow: Workflow) {
        workflows = [workflow]
        current = workflow.id
    }
    var active: Workflow {
        get { workflows.first { $0.id == current }! }
        set { if let i = workflows.firstIndex(where: { $0.id == current }) { workflows[i] = newValue } }
    }
    func validate() throws {
        guard version == 2, workflows.contains(where: { $0.id == current }),
            Set(workflows.map(\.id)).count == workflows.count
        else { throw GraphError.damaged }
        try workflows.forEach { try $0.validate() }
    }
}

struct WorkflowStore {
    let directory: URL
    private var file: URL { directory.appendingPathComponent("Workflows.json") }
    func url(_ asset: UUID) -> URL { directory.appendingPathComponent(asset.uuidString + ".png") }

    func saveImage(_ data: Data) throws -> UUID {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID()
        try data.write(to: url(id), options: .atomic)
        return id
    }
    func load(legacyStyle: Data?) throws -> Library {
        if FileManager.default.fileExists(atPath: file.path) {
            let data = try Data(contentsOf: file)
            var library = try JSONDecoder().decode(Library.self, from: data)
            if library.version == 1 {
                for index in library.workflows.indices { try library.workflows[index].upgradeWatermarks() }
                library.version = 2
                try library.validate()
                let backup = directory.appendingPathComponent("Workflows-before-0.4.json")
                if !FileManager.default.fileExists(atPath: backup.path) {
                    try data.write(to: backup, options: .atomic)
                }
                try save(library)
            } else {
                try library.validate()
                // 0.4 can reopen the library until a new transform is saved.
                let backup = directory.appendingPathComponent("Workflows-before-0.5.json")
                if !FileManager.default.fileExists(atPath: backup.path),
                    !library.workflows.contains(where: { workflow in
                        workflow.nodes.contains { $0.kind.isTransform || $0.kind == .countdown || $0.kind.introducedIn12 }
                    })
                {
                    try data.write(to: backup, options: .atomic)
                }
            }
            let backup = directory.appendingPathComponent("Workflows-before-0.7.json")
            if !FileManager.default.fileExists(atPath: backup.path),
                !library.workflows.contains(where: { $0.nodes.contains { $0.kind == .countdown || $0.kind.introducedIn12 } })
            {
                try Data(contentsOf: file).write(to: backup, options: .atomic)
            }
            let previous = directory.appendingPathComponent("Workflows-before-1.2.0.json")
            if !FileManager.default.fileExists(atPath: previous.path),
                !library.workflows.contains(where: { $0.nodes.contains { $0.kind.introducedIn12 } })
            {
                try Data(contentsOf: file).write(to: previous, options: .atomic)
            }
            if library.usesShortTitles != true {
                for index in library.workflows.indices { library.workflows[index].upgradeDefaultTitles() }
                library.usesShortTitles = true
            }
            return library
        }
        let style = legacyStyle.flatMap { try? JSONDecoder().decode(Mark.self, from: $0) } ?? Mark()
        let legacyImage = directory.appendingPathComponent("Logo.png")
        let logo =
            FileManager.default.fileExists(atPath: legacyImage.path)
            ? try saveImage(Data(contentsOf: legacyImage)) : nil
        let library = Library(.starter(mark: style, asset: logo))
        try save(library)
        return library
    }
    func save(_ library: Library) throws {
        try library.validate()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(library).write(to: file, options: .atomic)
    }
}
