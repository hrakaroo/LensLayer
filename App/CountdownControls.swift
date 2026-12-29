import SwiftUI

private struct TimerSettingsForm: View {
    @ObservedObject var studio: Studio
    let node: Node
    var applied: (() -> Void)?
    @State private var length = ""
    @State private var yellow = ""
    @State private var red = ""

    private var draft: CountdownSettings? {
        guard let duration = CountdownSettings.parse(length), let warning = CountdownSettings.parse(yellow),
            let end = CountdownSettings.parse(red)
        else { return nil }
        let value = CountdownSettings(duration: duration, yellow: warning, red: end)
        return value.valid ? value : nil
    }

    private func field(_ title: String, text: Binding<String>, color: Color) -> some View {
        HStack {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title)
            Spacer()
            TextField("MM:SS", text: text).labelsHidden().accessibilityLabel(title)
                .multilineTextAlignment(.center).font(.system(.body, design: .monospaced))
                .textFieldStyle(.roundedBorder).frame(width: 82)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                SectionTitle("Time remaining")
                Spacer()
                Text("MM:SS").font(.caption).foregroundStyle(Color.quiet)
            }
            field("Duration", text: $length, color: Color(nsColor: CountdownColor.green.ink))
            field("Yellow at", text: $yellow, color: Color(nsColor: CountdownColor.yellow.ink))
            field("Red at", text: $red, color: Color(nsColor: CountdownColor.red.ink))
            if draft == nil {
                Text("Use minutes or MM:SS up to 99:59. Duration must exceed yellow, and yellow must exceed red.")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Apply & Reset") {
                    guard let draft else { return }
                    studio.change(node.id) { $0.countdown = draft }
                    applied?()
                }.disabled(draft == nil || draft == node.preset)
                Spacer()
                Text("Stops at 00:00").font(.caption).foregroundStyle(Color.quiet)
            }
        }
        .onChange(of: node.preset, initial: true) { _, value in
            length = CountdownSettings.label(value.duration)
            yellow = CountdownSettings.label(value.yellow)
            red = CountdownSettings.label(value.red)
        }
    }
}

private struct TimerButtons: View {
    let studio: Studio
    let id: UUID
    let phase: Countdown.Phase

    private var title: String {
        switch phase {
        case .ready: return "Start"
        case .running: return "Pause"
        case .paused: return "Resume"
        case .finished: return "Restart"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                studio.countdowns.perform(phase == .running ? .pause : .start, on: id)
            } label: {
                Label(title, systemImage: phase == .running ? "pause.fill" : "play.fill")
                    .fontWeight(.semibold).foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .background(Color.jade, in: Capsule()).contentShape(Capsule())
            }.buttonStyle(.plain)
            Button {
                studio.countdowns.perform(.reset, on: id)
            } label: {
                Label("Reset", systemImage: "arrow.counterclockwise")
            }.disabled(phase == .ready)
        }.controlSize(.large)
    }
}

struct CountdownInspector: View {
    @ObservedObject var studio: Studio
    let node: Node
    @EnvironmentObject private var panel: CountdownPanel
    var body: some View {
        if let clock = studio.countdowns[node.id] {
            HStack {
                Text(clock.phase.rawValue).fontWeight(.medium).foregroundStyle(Color(nsColor: clock.color.ink))
                Spacer()
                Button {
                    panel.show(studio, node: node)
                } label: {
                    Label(
                        panel.id == node.id ? "Show controls" : "Pop out",
                        systemImage: "arrow.up.right.square")
                }.buttonStyle(.plain).foregroundStyle(Color.jade)
            }
            TimerButtons(studio: studio, id: node.id, phase: clock.phase)
            Divider()
            TimerSettingsForm(studio: studio, node: node)
            Divider()
            let layers = studio.graph.nodes.filter {
                $0.kind == .overlay && studio.graph.imagePath(to: $0.imageInput).contains(node.id)
            }
            if layers.isEmpty {
                Text("Connect the purple output to an Overlay to show the countdown on video.")
                    .foregroundStyle(Color.quiet)
            } else {
                ForEach(layers) { layer in
                    Button("Position in \(layer.title)") { studio.focus = layer.id }
                        .buttonStyle(.plain).foregroundStyle(Color.jade)
                }
            }
            Text("Pop out the controls, then minimize the builder. Closing the builder stops the session.")
                .font(.callout).foregroundStyle(Color.quiet)
        }
    }
}

private struct TimerRemote: View {
    @ObservedObject var studio: Studio
    let id: UUID
    let dock: () -> Void
    @State private var editing = false

    var body: some View {
        VStack(spacing: 12) {
            if let node = studio.graph.node(id), let clock = studio.countdowns[id] {
                HStack {
                    Label(clock.phase.rawValue, systemImage: "timer")
                        .foregroundStyle(Color(nsColor: clock.color.ink)).fontWeight(.medium)
                    Spacer()
                    Button {
                        editing = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }.accessibilityLabel("Edit timer settings").help("Edit duration and thresholds")
                        .popover(isPresented: $editing) {
                            TimerSettingsForm(studio: studio, node: node, applied: { editing = false })
                                .frame(width: 245).padding(16).preferredColorScheme(.dark)
                        }
                }.buttonStyle(.plain)
                Text(CountdownSettings.label(clock.seconds))
                    .font(.system(size: 68, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(Color(nsColor: clock.color.ink))
                    .frame(maxWidth: .infinity).padding(.vertical, 3)
                    .background(.black.opacity(0.36), in: RoundedRectangle(cornerRadius: 12))
                TimerButtons(studio: studio, id: id, phase: clock.phase)
                HStack {
                    Text(
                        "Yellow \(CountdownSettings.label(clock.preset.yellow))  ·  Red \(CountdownSettings.label(clock.preset.red))"
                    )
                    .font(.caption.monospacedDigit()).foregroundStyle(Color.quiet)
                    Spacer()
                    Button(action: dock) { Label("Dock", systemImage: "arrow.down.left.square") }
                        .buttonStyle(.plain).foregroundStyle(Color.jade)
                        .help("Return to the builder and select this countdown")
                }
            }
        }.padding(16).frame(width: 312).background(Color.panel)
            .preferredColorScheme(.dark).tint(Color.jade)
    }
}

/// An independent window keeps its controls when the editor is minimized or another app is active.
@MainActor
final class CountdownPanel: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var id: UUID?
    private var window: NSPanel?
    weak var editor: NSWindow?

    func show(_ studio: Studio, node: Node) {
        if id == node.id, let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        close()
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.title = node.title
        panel.delegate = self
        let view = NSHostingView(
            rootView: TimerRemote(studio: studio, id: node.id) { [weak self] in
                guard let self else { return }
                studio.focus = node.id
                if self.editor?.isMiniaturized == true { self.editor?.deminiaturize(nil) }
                self.editor?.makeKeyAndOrderFront(nil)
                self.close()
            })
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        panel.center()
        panel.setFrameAutosaveName("LensLayer.Countdown")
        window = panel
        id = node.id
        panel.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }
    func windowWillClose(_ notification: Notification) {
        window = nil
        id = nil
    }
    func refresh(_ graph: Workflow) {
        guard let id else { return }
        guard let node = graph.node(id) else {
            close()
            return
        }
        if window?.title != node.title { window?.title = node.title }
    }
}

struct EditorWindow: NSViewRepresentable {
    let panel: CountdownPanel
    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.panel = panel
        return view
    }
    func updateNSView(_ nsView: Probe, context: Context) {}
    final class Probe: NSView {
        weak var panel: CountdownPanel?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { panel?.editor = window }
        }
    }
}
