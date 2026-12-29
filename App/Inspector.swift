import AVFoundation
import SwiftUI

struct MonitorView: View {
    @ObservedObject var monitor: Monitor
    let studio: Studio
    let node: Node
    @State private var start: Mark?
    @State private var panStart: CropSettings?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.75)
                if studio.graph.path(to: node.id) == nil {
                    Label("Connect an input", systemImage: "cable.connector").foregroundStyle(Color.quiet)
                } else if let image = monitor.frames[node.id] {
                    Image(decorative: image, scale: 1).resizable()
                    if node.kind == .cropZoom, node.enabled, node.framing.zoom > 1 {
                        Color.clear.contentShape(Rectangle()).gesture(
                            DragGesture(coordinateSpace: .named("picture")).onChanged { value in
                                let origin = panStart ?? node.framing
                                panStart = origin
                                let x = value.translation.width / (geo.size.width * (origin.zoom - 1))
                                let y = value.translation.height / (geo.size.height * (origin.zoom - 1))
                                studio.change(node.id, group: "pan") {
                                    $0.framing.x = min(1, max(0, origin.x - x))
                                    $0.framing.y = min(1, max(0, origin.y - y))
                                }
                            }.onEnded { _ in panStart = nil })
                    }
                    if node.kind == .overlay, node.mark.visible, let logo = studio.images.image(for: node) {
                        let box = node.mark.rect(CGSize(width: logo.width, height: logo.height), in: geo.size)
                        Color.clear.frame(width: max(20, box.width), height: max(20, box.height))
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(coordinateSpace: .named("picture")).onChanged { value in
                                    let origin = start ?? node.mark
                                    start = origin
                                    studio.change(node.id, group: "position") {
                                        $0.mark.x = min(
                                            1,
                                            max(
                                                0,
                                                origin.x + value.translation.width / (geo.size.width - box.width)))
                                        $0.mark.y = min(
                                            1,
                                            max(
                                                0,
                                                origin.y + value.translation.height
                                                    / (geo.size.height - box.height)))
                                    }
                                }.onEnded { _ in start = nil }
                            )
                            .position(x: box.midX, y: box.midY)
                    }
                } else {
                    Text("Waiting for video").foregroundStyle(Color.quiet)
                }
            }.coordinateSpace(name: "picture")
        }.aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 9))
    }
}

struct LargePreview: View {
    @ObservedObject var studio: Studio
    let node: Node
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                ToolIcon(kind: node.kind)
                Text(node.title).font(.headline)
                Spacer()
                if node.kind == .overlay {
                    Text("Drag the layer to position it").foregroundStyle(Color.quiet)
                } else if node.kind == .cropZoom, node.enabled, node.framing.zoom > 1 {
                    Text("Drag to reframe").foregroundStyle(Color.quiet)
                }
                Button("Done") { studio.expanded = false }.keyboardShortcut(.defaultAction)
            }
            if node.video {
                MonitorView(monitor: studio.monitor, studio: studio, node: node)
            } else {
                DataPreview(studio: studio, node: node).frame(height: 350)
            }
        }.padding(18).frame(
            width: min(
                920, (NSScreen.main?.visibleFrame.width ?? 1060) * 0.8,
                ((NSScreen.main?.visibleFrame.height ?? 720) - 140) * 16 / 9)
        ).background(Color.panel)
    }
}

struct Inspector: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Inspector").font(.system(size: 15, weight: .semibold))
                Spacer()
                if let n = studio.current {
                    if n.kind != .camera {
                        Button {
                            studio.add(n.kind, at: CGPoint(x: n.position.x, y: n.position.y + 204), copying: n)
                            studio.fitRequest += 1
                        } label: {
                            Image(systemName: "plus.square.on.square")
                        }.help("Duplicate node")
                    }
                    Button {
                        studio.remove(n.id)
                    } label: {
                        Image(systemName: "trash")
                    }.help("Delete node")
                }
            }.buttonStyle(.plain)
            if let node = studio.current {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            ToolIcon(kind: node.kind)
                            TextField(
                                node.kind.title,
                                text: Binding(
                                    get: { node.name },
                                    set: { value in
                                        studio.change(node.id, group: "name", render: false) {
                                            $0.name = String(value.prefix(40))
                                        }
                                    })
                            ).textFieldStyle(.plain).font(.headline)
                            Button {
                                studio.expanded = true
                            } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                            }.buttonStyle(.plain).help("Enlarge preview")
                        }
                        if node.video {
                            MonitorView(monitor: studio.monitor, studio: studio, node: node)
                        } else {
                            DataPreview(studio: studio, node: node).frame(height: 135)
                        }
                        if node.kind.hasImageInput { inputs(node, secondary: true) }
                        if node.kind.hasInput { inputs(node) }
                        Divider()
                        switch node.kind {
                        case .cropZoom, .colorCorrection: AdjustmentInspector(studio: studio, node: node)
                        case .record, .snapshot: FileInspector(studio: studio, node: node)
                        case .overlay: overlay(node)
                        case .mirror, .flipVertical: transform(node)
                        case .backgroundBlur, .replaceBackground:
                            BackgroundInspector(studio: studio, node: node)
                        case .image: imageSource(node)
                        case .countdown: CountdownInspector(studio: studio, node: node)
                        case .watermark: EmptyView()
                        case .file, .http, .sample, .extract, .text: FeedInspector(studio: studio, node: node)
                        case .camera: camera
                        case .output: output(node)
                        case .preview:
                            Text(
                                "This branch stays local. Compare it with Video Out without changing what Zoom sees."
                            )
                            .foregroundStyle(Color.quiet)
                            Button("Enlarge preview") { studio.expanded = true }
                        }
                    }.padding(.bottom, 12).id(node.id)
                }
            } else {
                Text("Select a node to preview it and edit its settings.").foregroundStyle(Color.quiet)
                Spacer()
            }
        }.padding(.horizontal, 18).padding(.top, 20).frame(width: 300)
    }
    func inputs(_ node: Node, secondary: Bool = false) -> some View {
        let signal: Signal = secondary ? .image : node.inputType ?? .video
        let local = secondary && node.kind == .replaceBackground
            ? (node.asset == nil ? "Built-in landscape" : "Chosen image") : "Disconnected"
        return
            HStack {
                Circle().fill(Color(nsColor: signal.color)).frame(width: 8, height: 8)
                Text(signal.rawValue).foregroundStyle(Color.quiet)
                Spacer()
                Picker(
                    signal.rawValue,
                    selection: Binding<UUID?>(
                        get: { secondary ? node.imageInput : node.input },
                        set: { studio.link($0, to: node.id, secondary: secondary) })
                ) {
                    Text(local).tag(nil as UUID?)
                    ForEach(
                        studio.graph.nodes.filter {
                            (try? studio.graph.checkLink($0.id, to: node.id, secondary: secondary)) != nil
                        }
                    ) {
                        source in
                        Text(source.title).tag(Optional(source.id))
                    }
                }.labelsHidden().frame(maxWidth: 180)
            }
    }
    @ViewBuilder private func transform(_ node: Node) -> some View {
        HStack {
            SectionTitle(node.kind.title)
            Spacer()
            Toggle(
                "Enabled",
                isOn: Binding(
                    get: { node.enabled },
                    set: { enabled in
                        studio.change(node.id) {
                            var settings = $0.transform ?? TransformSettings()
                            settings.enabled = enabled
                            $0.transform = settings
                        }
                    })
            ).toggleStyle(.switch).controlSize(.small)
        }
        if node.input == nil && studio.graph.receivers(of: node.id).isEmpty {
            Picker(
                "Ports",
                selection: Binding(
                    get: { node.transformsImage },
                    set: { image in
                        studio.change(node.id) {
                            $0.transform = TransformSettings(image: image, enabled: node.enabled)
                        }
                    })
            ) {
                Text("Video").tag(false)
                Text("Image").tag(true)
            }.pickerStyle(.segmented)
        }
        Label(node.kind == .mirror ? "Swap left and right" : "Swap top and bottom", systemImage: node.kind.symbol)
            .foregroundStyle(Color(nsColor: node.kind.tint))
        Text(
            node.transformsImage
                ? "Only this image changes. Connect the purple output to an Overlay."
                : "Place this before Overlay to keep text readable, or after it to flip the whole frame."
        )
        .font(.callout).foregroundStyle(Color.quiet)
        Text("Combine Mirror and Flip Vertical for a 180° rotation.").font(.callout).foregroundStyle(Color.quiet)
    }

    var camera: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Device")
            HStack {
                Picker(
                    "Camera",
                    selection: Binding(
                        get: { studio.selected },
                        set: { value in
                            studio.selected = value
                            studio.edit(render: false) { $0.cameraID = value }
                        })
                ) {
                    if studio.devices.isEmpty { Text("No camera found").tag("") }
                    ForEach(studio.devices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                }.labelsHidden()
                Button {
                    studio.discover()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }.help("Refresh cameras")
            }.disabled(studio.running)
            Text(
                studio.running
                    ? "Stop the camera to change devices."
                    : "The sample scene lets you edit before starting the camera."
            ).foregroundStyle(Color.quiet)
        }
    }
    func output(_ node: Node) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Destination")
            Label("LensLayer Virtual Camera", systemImage: "video.fill")
            if node.id == studio.graph.program {
                Label(studio.sending ? "Publishing" : "Selected output", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.jade)
            } else {
                Button("Use this output") { studio.edit { $0.program = node.id } }
            }
            Text(
                studio.previewOnly
                    ? "Open the signed app to publish."
                    : "One route can publish at a time. Select this camera in Zoom, then start the camera and publish."
            )
            .foregroundStyle(Color.quiet)
        }
    }
    @ViewBuilder private func imageSource(_ node: Node) -> some View {
        let targets = studio.graph.receivers(of: node.id)
        SectionTitle(node.kind.title)
        Text(node.imageName ?? (node.asset == nil ? "Built-in logo" : "Imported image"))
            .lineLimit(1).truncationMode(.middle).foregroundStyle(Color.quiet)
        HStack {
            Button("Choose image…") { studio.chooseImage(for: node.id) }
            if node.asset != nil {
                Button("Use built-in") {
                    studio.change(node.id) {
                        $0.asset = nil
                        $0.imageName = nil
                    }
                }.buttonStyle(.plain).foregroundStyle(Color.jade)
            }
        }
        if targets.isEmpty {
            Text("Connect to Overlay or Wallpaper using a purple port.").foregroundStyle(
                Color.quiet)
        } else {
            Divider()
            SectionTitle(targets.count == 1 ? "Used by" : "Shared by \(targets.count) nodes")
            if targets.count > 1 {
                Text("Changing this image updates every connected node.").font(.callout).foregroundStyle(
                    Color.quiet)
            }
            ForEach(targets) { target in
                Button {
                    studio.focus = target.id
                } label: {
                    HStack {
                        ToolIcon(kind: target.kind)
                        Text(target.title).lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Color.quiet)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("Edit connected node")
            }
        }
    }

    @ViewBuilder private func overlay(_ node: Node) -> some View {
        HStack {
            SectionTitle(node.kind.title)
            Spacer()
            Toggle(
                "Visible",
                isOn: Binding(
                    get: { node.mark.visible },
                    set: { value in
                        studio.change(node.id) { $0.mark.visible = value }
                    })
            ).toggleStyle(.switch).controlSize(.small)
        }
        if let source = studio.graph.node(node.imageInput) {
            if source.kind == .image {
                let count = studio.graph.receivers(of: source.id).count
                HStack {
                    if count == 1 {
                        Button("Choose image…") { studio.chooseImage(for: source.id) }
                    } else {
                        Text("Shared by \(count) nodes").foregroundStyle(Color.quiet)
                    }
                    Spacer()
                    Button("Edit source") { studio.focus = source.id }.buttonStyle(.plain).foregroundStyle(
                        Color.jade)
                }
                if studio.images.blocks(node) {
                    Text("Missing image. Choose a replacement to publish this route.").foregroundStyle(.orange)
                }
            } else if source.kind.isTransform {
                Button("Edit \(source.title)") { studio.focus = source.id }.buttonStyle(.plain).foregroundStyle(
                    Color.jade)
                if studio.images.blocks(node) {
                    Text("Missing image. Choose a replacement in the Image node.").foregroundStyle(.orange)
                }
            } else {
                Button(source.kind == .countdown ? "Edit countdown" : "Edit text") { studio.focus = source.id }.buttonStyle(.plain).foregroundStyle(Color.jade)
            }
        } else {
            Text("Connect Image, Countdown or Text to the purple port.").foregroundStyle(Color.quiet)
            Button("Add \(NodeKind.image.title)") { studio.quickAdd(.image) }
        }
        slider("Opacity", node, \.opacity, 0...1)
        slider("Width", node, \.size, 0.05...0.8)
        slider("Softness", node, \.softness, 0...4, pixels: true)
        HStack(spacing: 6) {
            ForEach(0..<4) { i in
                Button {
                    studio.change(node.id) {
                        $0.mark.x = i % 2 == 0 ? 0.04 : 0.96
                        $0.mark.y = i < 2 ? 0.06 : 0.94
                    }
                } label: {
                    Image(
                        systemName: ["arrow.up.left", "arrow.up.right", "arrow.down.left", "arrow.down.right"][i])
                }.help(["Top left", "Top right", "Bottom left", "Bottom right"][i])
            }
            Spacer()
            Button("Reset") {
                studio.change(node.id) {
                    $0.mark =
                        studio.graph.node(studio.graph.imagePath(to: node.imageInput).first)?.kind == .image
                        ? Mark() : Node(.overlay, at: .zero).mark
                }
            }
            .buttonStyle(.plain).foregroundStyle(Color.jade).help(
                "Reset placement and appearance while keeping the source")
        }
        Text("Drag the layer in the preview to position it.").font(.callout).foregroundStyle(Color.quiet)
    }
    func slider(
        _ name: String, _ node: Node, _ key: WritableKeyPath<Mark, Double>, _ range: ClosedRange<Double>,
        pixels: Bool = false
    ) -> some View {
        let value = node.mark[keyPath: key]
        return VStack(spacing: 4) {
            HStack {
                Text(name)
                Spacer()
                Text(pixels ? String(format: "%.1f px", value) : "\(Int((value*100).rounded()))%")
                    .foregroundStyle(Color.quiet).monospacedDigit()
            }
            Slider(
                value: Binding(
                    get: { value },
                    set: { number in
                        studio.change(node.id, group: name) { $0.mark[keyPath: key] = number }
                    }), in: range
            ).controlSize(.small).accessibilityLabel(name)
        }
    }
}
