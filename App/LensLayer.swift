import AVFoundation
import SwiftUI

@main
struct LensLayer: App {
    @NSApplicationDelegateAdaptor(LensLayerDelegate.self) private var delegate
    static let editorID = "studio"

    var body: some Scene {
        Window("LensLayer", id: Self.editorID) {
            Desk(studio: delegate.studio)
                .preferredColorScheme(.dark)
                .onAppear { delegate.studio.openEditor() }
        }
        .defaultSize(width: 1280, height: 770)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            CameraMenu(studio: delegate.studio)
        } label: {
            CameraMenuIcon(studio: delegate.studio)
        }
    }
}

// The editor can be closed when Quit arrives. Own the session and its cleanup at app scope.
final class LensLayerDelegate: NSObject, NSApplicationDelegate {
    let studio = Studio()

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard studio.recordingID != nil || studio.finishingID != nil || studio.snapshotID != nil else {
            return .terminateNow
        }
        studio.finishBeforeQuitting { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) { studio.shutdown() }
}

private extension Studio {
    var appName: String { previewOnly ? "LensLayer Preview" : "LensLayer" }
    var cameraStatus: String {
        if recordingID != nil { return sending ? "Publishing · Recording" : "Recording" }
        if finishingID != nil { return "Finishing recording…" }
        if sending { return "Publishing" }
        return running ? "Camera on · Local only" : "Camera off"
    }
    var menuStatus: String { "\(appName) · \(cameraStatus)" }
}

private struct CameraMenuIcon: View {
    @ObservedObject var studio: Studio
    var body: some View {
        let symbol = studio.recordingID != nil
            ? "record.circle.fill" : (studio.sending ? "square.stack.3d.up.fill" : "square.stack.3d.up")
        if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: studio.menuStatus) {
            Image(nsImage: icon).renderingMode(.template)
                .accessibilityLabel(studio.menuStatus)
                .help(studio.menuStatus)
        } else {
            Text(studio.appName)
        }
    }
}

private struct CameraMenu: View {
    @ObservedObject var studio: Studio
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(studio.menuStatus)
        Divider()
        Button("Show \(studio.appName)") {
            NSApp.activate()
            openWindow(id: LensLayer.editorID)
        }
        if studio.recordingID != nil {
            Button("Stop Recording") { studio.stopRecording() }
        }
        ForEach(studio.graph.nodes.filter { $0.kind.isFileOutput }) { node in
            if node.kind == .snapshot || studio.recordingID == nil {
                let action = node.kind == .snapshot ? "Take Snapshot" : "Start Recording"
                Button(node.title == node.kind.title ? action : action + " · " + node.title) {
                    studio.captureFile(node.id)
                }.disabled(!studio.canCapture(node))
            }
        }
        if studio.sending {
            Button("Stop Publishing") { studio.stopPublishing() }
        }
        if studio.running {
            Button("Stop Camera") { studio.stop() }
        }
        Divider()
        Button("Quit \(studio.appName)") { NSApp.terminate(nil) }
    }
}

extension Color {
    static let jade = Color(nsColor: NSColor(rgb: 0x69e4c5))
    static let panel = Color(nsColor: NSColor(rgb: 0x1b1e24))
    static let quiet = Color(nsColor: NSColor(rgb: 0xa8afbe))
    static let tile = Color.white.opacity(0.055)
}

struct SectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.3).foregroundStyle(
            Color.quiet)
    }
}
struct ToolIcon: View {
    let kind: NodeKind
    var body: some View {
        Image(systemName: kind.symbol).font(.system(size: 14, weight: .medium))
            .foregroundStyle(Color(nsColor: kind.tint)).frame(width: 30, height: 30)
            .background(Color(nsColor: kind.tint).opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct Tool: View {
    let viewport: Viewport
    @ObservedObject var studio: Studio
    let kind: NodeKind
    @State private var hover = false
    private var hint: String {
        switch kind {
        case .cropZoom, .colorCorrection: return "Drop on a blue wire before Overlay to leave graphics unchanged"
        case .record: return "Drop on a blue wire to branch off a video-only MP4 recording"
        case .snapshot: return "Drop on a blue wire to save a full-resolution PNG from that point"
        case .mirror, .flipVertical: return "Drop onto a blue video wire or a purple image wire"
        case .backgroundBlur, .replaceBackground: return "Drop on a blue wire before Overlay to keep graphics sharp"
        case .watermark: return "Add an Image and an Overlay together"
        case .countdown: return "Drop on a video wire for a countdown overlay, or on empty space for a local timer"
        default: return "Drag onto the canvas or click to add beside the selection"
        }
    }
    var body: some View {
        HStack(spacing: 9) {
            ToolIcon(kind: kind)
            Text(kind.title).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "circle.grid.2x3.fill").font(.system(size: 11)).foregroundStyle(.secondary)
        }.padding(8).background(Color.white.opacity(hover ? 0.11 : 0.045), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle()).onHover { hover = $0 }
            .overlay { ToolHandle(kind: kind, viewport: viewport, studio: studio) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(kind.title)
            .help(hint)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { studio.quickAdd(kind) }
    }
}

struct Toolbox: View {
    let viewport: Viewport
    @ObservedObject var studio: Studio
    @State private var query = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Toolbox").font(.system(size: 15, weight: .semibold))
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.quiet)
                TextField("Search tools", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }.buttonStyle(.plain)
                }
            }.padding(8).background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    tools("Sources", [.camera, .image, .countdown])
                    tools("Backgrounds", [.backgroundBlur, .replaceBackground])
                    tools("Layers", [.overlay])
                    tools("Shortcuts", [.watermark])
                    tools("Data", [.http, .file, .sample, .extract, .text])
                    tools("Transforms", [.mirror, .flipVertical, .cropZoom, .colorCorrection])
                    tools("Destinations", [.preview, .output, .record, .snapshot])
                    if !NodeKind.allCases.contains(where: matches) {
                        Text("No matching tools").foregroundStyle(.secondary)
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    ForEach(Signal.allCases, id: \.self) { signal in
                        HStack(spacing: 3) {
                            Circle().fill(Color(nsColor: signal.color)).frame(width: 6, height: 6)
                            Text(signal.rawValue)
                        }
                    }
                }.font(.system(size: 9, weight: .medium))
                Text("Drag to place · Click to add")
            }.font(.system(size: 11)).foregroundStyle(Color.quiet)
        }.padding(.horizontal, 14).padding(.vertical, 20).frame(width: 195)
    }
    private func matches(_ kind: NodeKind) -> Bool {
        if query.isEmpty || kind.title.localizedCaseInsensitiveContains(query)
            || kind.previousTitle?.localizedCaseInsensitiveContains(query) == true
        { return true }
        switch kind {
        case .cropZoom: return "crop zoom pan framing".localizedCaseInsensitiveContains(query)
        case .colorCorrection: return "brightness contrast saturation warmth colour".localizedCaseInsensitiveContains(query)
        case .record: return "save video movie mp4 h264 recording".localizedCaseInsensitiveContains(query)
        case .snapshot: return "save still photo png screenshot".localizedCaseInsensitiveContains(query)
        case .countdown: return "timer speaker time stopwatch clock".localizedCaseInsensitiveContains(query)
        case .mirror: return "flip horizontal left right".localizedCaseInsensitiveContains(query)
        case .flipVertical: return "upside down top bottom".localizedCaseInsensitiveContains(query)
        case .backgroundBlur: return "portrait bokeh person".localizedCaseInsensitiveContains(query)
        case .replaceBackground: return "virtual backdrop image photo person".localizedCaseInsensitiveContains(query)
        default: return false
        }
    }
    @ViewBuilder func tools(_ title: String, _ kinds: [NodeKind]) -> some View {
        let shown = kinds.filter(matches)
        if !shown.isEmpty {
            SectionTitle(title).padding(.top, 10)
            ForEach(shown) { kind in Tool(viewport: viewport, studio: studio, kind: kind) }
        }
    }
}

struct Desk: View {
    @ObservedObject var studio: Studio
    @StateObject private var installer = Installer()
    @StateObject private var viewport = Viewport()
    @StateObject private var timerPanel = CountdownPanel()
    private enum Naming: String {
        case blank = "New workflow"
        case data = "JSON overlay example"
        case example = "Two-output example"
        case copy = "Duplicate workflow"
        case rename = "Rename workflow"
    }
    @State private var naming: Naming = .blank
    @State private var namingPresented = false
    @State private var name = ""
    @State private var confirmDelete = false
    @State private var help = false
    private var hasCamera: Bool { studio.graph.nodes.contains { $0.kind == .camera } }
    private var canPublish: Bool { studio.running && studio.routeReady && !studio.previewOnly }
    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if !studio.issue.isEmpty {
                HStack {
                    Image(systemName: "exclamationmark.circle")
                    Text(studio.issue)
                    Spacer()
                    Button {
                        studio.issue = ""
                    } label: {
                        Image(systemName: "xmark")
                    }.buttonStyle(.plain)
                }.padding(10).foregroundStyle(.orange).background(.orange.opacity(0.1))
            }
            HStack(spacing: 0) {
                Toolbox(viewport: viewport, studio: studio)
                Divider()
                canvas
                Divider()
                Inspector(studio: studio).environmentObject(timerPanel)
            }
            Divider()
            status
        }.frame(minWidth: 1020, minHeight: 645)
            .background(Color.panel).tint(Color.jade)
            .background(EditorWindow(panel: timerPanel))
            .onChange(of: studio.graph.id) { timerPanel.close() }
            .onChange(of: studio.graph.node(timerPanel.id)?.title) { timerPanel.refresh(studio.graph) }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { event in
                guard let window = event.object as? NSWindow, window === timerPanel.editor else { return }
                timerPanel.close()
                studio.closeEditor()
            }
            .alert(naming.rawValue, isPresented: $namingPresented) {
                TextField("Workflow name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let title = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
                    guard !title.isEmpty else { return }
                    switch naming {
                    case .rename: studio.edit(render: false) { $0.name = title }
                    case .copy: studio.create(studio.graph.copy(named: title))
                    case .data: studio.create(.dataExample(name: title))
                    case .example: studio.create(.example(name: title))
                    case .blank: studio.create(Workflow(name: title))
                    }
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .alert("Delete “\(studio.graph.name)”?", isPresented: $confirmDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { studio.deleteWorkflow() }
            } message: {
                Text("This removes the workflow and its connections. This action cannot be undone.")
            }
            .sheet(isPresented: $studio.expanded) {
                if let node = studio.current {
                    LargePreview(studio: studio, node: node).preferredColorScheme(.dark)
                }
            }
    }

    var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "square.3.layers.3d").font(.system(size: 23, weight: .medium)).foregroundStyle(
                Color.jade)
            Text("LensLayer").font(.system(size: 17, weight: .bold)).padding(.leading, -7)
            Divider().frame(height: 22)
            Menu {
                ForEach(studio.library.workflows) { workflow in
                    Button {
                        studio.selectWorkflow(workflow.id)
                    } label: {
                        if workflow.id == studio.library.current {
                            Label(workflow.name, systemImage: "checkmark")
                        } else {
                            Text(workflow.name)
                        }
                    }
                }
                Divider()
                Button("New blank workflow…") {
                    name = "Untitled"
                    naming = .blank
                    namingPresented = true
                }
                Button("JSON overlay example…") {
                    name = "Sample ticker"
                    naming = .data
                    namingPresented = true
                }
                Button("Two-output example…") {
                    name = "Split feed"
                    naming = .example
                    namingPresented = true
                }
                Button("Duplicate workflow…") {
                    name = studio.graph.name + " copy"
                    naming = .copy
                    namingPresented = true
                }
                Button("Rename…") {
                    name = studio.graph.name
                    naming = .rename
                    namingPresented = true
                }
                Button("Delete workflow…") { confirmDelete = true }.disabled(studio.library.workflows.count < 2)
            } label: {
                HStack {
                    Text(String(studio.graph.name.prefix(20)) + (studio.graph.name.count > 20 ? "…" : ""))
                        .lineLimit(1).fontWeight(.medium)
                    Image(systemName: "chevron.down").font(.caption)
                }
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: 200, alignment: .leading).clipped()
            Spacer(minLength: 4)
            HStack(spacing: 7) {
                Circle().fill(studio.running ? Color.jade : Color.quiet).frame(width: 7, height: 7)
                Text(
                    studio.running
                        ? studio.devices.first(where: { $0.uniqueID == studio.selected })?.localizedName ?? "Live"
                        : "Sample scene"
                )
                .foregroundStyle(Color.quiet).lineLimit(1).frame(maxWidth: 155, alignment: .leading)
            }.fixedSize(horizontal: true, vertical: false)
            Button {
                if studio.running { studio.stop() } else { studio.start() }
            } label: {
                Label(
                    studio.running ? "Stop camera" : "Start camera",
                    systemImage: studio.running ? "video.slash" : "video"
                )
                .padding(.vertical, 8).padding(.horizontal, 12)
                .background(Color.tile, in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain).disabled(!hasCamera || studio.selected.isEmpty)
                .help(
                    hasCamera
                        ? "Closing the editor keeps the camera on. Stop it here or in the menu bar."
                        : "Add a Camera node first")
            Button {
                studio.toggleOutput()
            } label: {
                Label(
                    studio.sending ? "Stop publishing" : "Publish video",
                    systemImage: studio.sending ? "stop.fill" : "antenna.radiowaves.left.and.right"
                )
                .fontWeight(.semibold).foregroundStyle(canPublish || studio.sending ? Color.black : Color.white)
                .padding(.vertical, 8).padding(.horizontal, 14)
                .background(
                    studio.sending
                        ? Color.orange : (canPublish ? Color.jade : Color(nsColor: NSColor(rgb: 0x315b54))),
                    in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain).disabled(!canPublish && !studio.sending).opacity(
                canPublish || studio.sending ? 1 : 0.85
            )
            .help(
                studio.previewOnly
                    ? "Use the signed app to publish" : "Start the camera and connect it to the selected Video Out"
            )
        }.padding(.horizontal, 20).frame(height: 60)
    }

    var canvas: some View {
        ZStack {
            Workspace(studio: studio, viewport: viewport)
            if studio.graph.nodes.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 34))
                        .foregroundStyle(Color.jade)
                    Text("Build your workflow").font(.title3.bold())
                    Text("Drag a Camera here to start.").foregroundStyle(Color.quiet)
                }.allowsHitTesting(false)
            }
            VStack {
                HStack {
                    HStack(spacing: 15) {
                        Button {
                            studio.undo()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                        }
                        .disabled(!studio.canUndo).help("Undo")
                        Button {
                            studio.redo()
                        } label: {
                            Image(systemName: "arrow.uturn.forward")
                        }
                        .disabled(!studio.canRedo).help("Redo")
                        Divider().frame(height: 14)
                        Button {
                            studio.arrange()
                        } label: {
                            Label("Arrange", systemImage: "point.3.connected.trianglepath.dotted")
                        }
                    }.padding(.vertical, 9).padding(.horizontal, 13).background(
                        Color.panel, in: RoundedRectangle(cornerRadius: 9))
                    Spacer()
                    Button {
                        help.toggle()
                    } label: {
                        Image(systemName: "questionmark.circle").font(.title3)
                    }
                    .popover(isPresented: $help) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Editing the workflow").font(.headline)
                            Text(
                                "Drag between matching ports to connect nodes.\nDrag from one port again to branch."
                            )
                            Text(
                                "Drop a layer on a video wire to insert it.\nClick a wire and press Delete to disconnect."
                            )
                            Text(
                                "Drag the background to pan. Pinch or ⌘ scroll to zoom.\nPress F to fit, or Space to enlarge a selected node."
                            )
                            Text(
                                "Watermark adds Image and Overlay together.\nUse the purple port for an image or text."
                            )
                            Text(
                                "Drop Mirror or Flip Vertical onto a blue or purple wire.\nPut them before Overlay to keep text readable."
                            )
                            Text("Drop Countdown on a video wire. Select it and click Pop out to control it separately.")
                            Text("Place background effects before Overlay and turn off Zoom’s own blur.")
                            Text("Drop Record to File or Snapshot on a blue wire to save that branch. Choose a folder in the inspector.")
                            Text("Changing the active route stops publishing.").foregroundStyle(Color.quiet)
                            Text(
                                "Closing this window keeps LensLayer running. Use the layers icon in the menu bar to reopen it, stop the camera or quit."
                            )
                        }.padding(20)
                    }
                }
                Spacer()
                HStack {
                    HStack(spacing: 13) {
                        Button {
                            viewport.view?.scale(1 / 1.2)
                        } label: {
                            Image(systemName: "minus")
                        }.help("Zoom out")
                        Text("\(viewport.percent)%").monospacedDigit().frame(width: 40)
                        Button {
                            viewport.view?.scale(1.2)
                        } label: {
                            Image(systemName: "plus")
                        }.help("Zoom in")
                        Divider().frame(height: 14)
                        Button {
                            viewport.view?.fit()
                        } label: {
                            Image(systemName: "viewfinder")
                        }.help("Fit workflow (F)")
                    }.padding(.vertical, 9).padding(.horizontal, 13).background(
                        Color.panel, in: RoundedRectangle(cornerRadius: 9))
                    Spacer()
                    Text(
                        "\(studio.graph.nodes.count) nodes   ·   \(studio.graph.nodes.compactMap(\.input).count + studio.graph.nodes.compactMap(\.imageInput).count) connections"
                    )
                    .font(.caption).foregroundStyle(Color.quiet)
                }
            }.buttonStyle(.plain).padding(16)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    var status: some View {
        HStack(spacing: 12) {
            Label(
                studio.saveState, systemImage: studio.saveState == "Saved" ? "checkmark.circle" : "externaldrive"
            )
            .foregroundStyle(studio.saveState == "Unsaved" ? Color.orange : Color.quiet)
            Divider().frame(height: 12)
            Text("1280 × 720  ·  30 fps")
            Spacer()
            if studio.recordingID != nil {
                Button { studio.stopRecording() } label: {
                    HStack(spacing: 5) {
                        Circle().fill(.red).frame(width: 7, height: 7)
                        Text(studio.startedRecording, style: .timer).monospacedDigit().fixedSize()
                        Text("Stop recording")
                    }
                }.buttonStyle(.plain).foregroundStyle(.white)
            } else if studio.finishingID != nil {
                Text("Finishing recording…")
            }
            if !installer.message.isEmpty { Text(installer.message).lineLimit(1) }
            if !studio.graph.outputs.isEmpty {
                Menu {
                    ForEach(studio.graph.outputs) { out in
                        Button(out.title) { studio.edit { $0.program = out.id } }
                    }
                } label: {
                    Text(String((studio.graph.node(studio.graph.program)?.title ?? "Select output").prefix(28)))
                }.fixedSize()
            }
            Circle().fill(studio.sending ? Color.jade : Color.quiet).frame(width: 6, height: 6)
            Text(studio.previewOnly ? "Preview only" : (studio.sending ? "Publishing" : "Not publishing"))
            Divider().frame(height: 12)
            Menu("Setup") {
                Button("Install or update camera") { installer.request() }
                Button("Remove camera") { installer.request(remove: true) }
            }.fixedSize().disabled(studio.previewOnly || installer.busy)
        }.font(.system(size: 11)).foregroundStyle(Color.quiet).padding(.horizontal, 16).frame(height: 36)
    }
}
