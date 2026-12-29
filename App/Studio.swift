import AVFoundation
import AppKit
import Combine
import CoreImage
import SystemExtensions
import UniformTypeIdentifiers

/// Only preview surfaces subscribe to this stream. Keep the editor out of the frame loop.
final class Monitor: ObservableObject {
    @Published var frames: [UUID: CGImage] = [:]
}

final class Studio: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let monitor = Monitor()
    let feeds = Feeds()
    let countdowns = Countdowns()
    private var lastText = [UUID: CGImage]()
    private(set) var images = SourceImages()
    @Published var issue = ""
    @Published var devices: [AVCaptureDevice] = []
    @Published var selected = ""
    @Published private(set) var running = false
    @Published private(set) var sending = false
    @Published private(set) var recordingID: UUID?
    @Published private(set) var finishingID: UUID?
    @Published private(set) var snapshotID: UUID?
    @Published private(set) var savedFiles = [UUID: URL]()
    private(set) var startedRecording = Date()
    private let fileWork = DispatchGroup()
    @Published private(set) var library: Library
    @Published var focus: UUID? { didSet { if oldValue != focus { refreshFocus() } } }
    @Published var expanded = false
    @Published var fitRequest = 0
    @Published private(set) var saveState = "Saved"
    private var past: [Workflow] = []
    private var future: [Workflow] = []
    private var lastEdit: (key: String, time: TimeInterval)?
    private var assets: [UUID: CGImage] = [:]
    private var pendingSave: DispatchWorkItem?
    private var saveBlocked = false
    private let store: WorkflowStore
    private var captureActivity: NSObjectProtocol?
    private let queue = DispatchQueue(label: "LensLayer.capture", qos: .userInitiated)
    // Read and written on the capture queue. A closed editor needs no branch thumbnails.
    private var editorOpen = false
    private let session = AVCaptureSession()
    private let renderer = Renderer()
    private var channel: FrameChannel?
    private var movie: MovieWriter?
    private var photo: (id: UUID, file: ExportFile, workflow: UUID, live: Bool)?
    private var previewID: UUID?
    private var lastPreview = 0.0
    private var lastFrame = 0.0
    private var generation = 0
    private var timer: Timer?
    private let previewSlot = DispatchSemaphore(value: 1)
    private var revision = 0
    private var configuredRevision = 0
    private var pendingConfiguration: DispatchWorkItem?

    var graph: Workflow { library.active }
    var current: Node? { graph.node(focus) }
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var previewOnly: Bool { Bundle.main.bundleIdentifier == "com.jgerth.LensLayer.Preview" }
    var routeReady: Bool { ready(graph.program) }

    init(store: WorkflowStore = WorkflowStore(directory: URL.applicationSupportDirectory.appending(path: "LensLayer")))
    {
        self.store = store
        var loadError: Error?
        do {
            library = try store.load(legacyStyle: UserDefaults.standard.data(forKey: "style"))
        } catch {
            library = Library(.starter())
            loadError = error
        }
        super.init()
        countdowns.changed = { [weak self] in
            guard let self else { return }
            self.objectWillChange.send()
            self.updateGraphics()
        }
        feeds.changed = { [weak self] in
            guard let self else { return }
            self.feeds.evaluate(self.graph)
            self.objectWillChange.send()
            let next = self.feeds.images
            if self.lastText.count != next.count
                || next.contains(where: { self.lastText[$0.key] !== $0.value })
            {
                self.configure()
            }
        }
        if let error = loadError {
            saveBlocked = true
            saveState = "Read only"
            issue = "Cannot load workflows. Original files preserved. " + error.localizedDescription
        }
        loadActive()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.running else { return }
            let token = self.generation
            self.queue.async {
                if CACurrentMediaTime() - self.lastFrame > 4 {
                    DispatchQueue.main.async {
                        guard self.running, token == self.generation else { return }
                        self.stop()
                        self.issue = "Camera stopped responding. Check the connection and try again."
                    }
                }
            }
        }
    }

    private func loadActive() {
        past = []
        future = []
        lastEdit = nil
        assets = [:]
        savedFiles = [:]
        for asset in Set(graph.nodes.compactMap(\.asset)) {
            assets[asset] = load(store.url(asset))
            if assets[asset] == nil { issue = "An image is missing. Select its source or background and choose it again." }
        }
        selected = graph.cameraID ?? ""
        discover()
        monitor.frames = [:]
        focus = graph.nodes.first(where: { $0.kind == .overlay })?.id ?? graph.nodes.first?.id
        configure()
        fitRequest += 1
    }

    func selectWorkflow(_ id: UUID) {
        guard library.current != id, library.workflows.contains(where: { $0.id == id }) else { return }
        stop()
        library.current = id
        loadActive()
        save()
    }
    func create(_ workflow: Workflow) {
        library.workflows.append(workflow)
        selectWorkflow(workflow.id)
    }
    func deleteWorkflow() {
        let previous = library.current
        guard let other = library.workflows.first(where: { $0.id != previous }) else { return }
        selectWorkflow(other.id)
        library.workflows.removeAll { $0.id == previous }
        save()
    }
    private func scheduleSave() {
        guard !saveBlocked else { return }
        pendingSave?.cancel()
        saveState = "Saving…"
        let work = DispatchWorkItem { [weak self] in self?.save() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }
    func save() {
        pendingSave?.cancel()
        pendingSave = nil
        guard !saveBlocked else { return }
        do {
            try store.save(library)
            saveState = "Saved"
        } catch {
            saveState = "Unsaved"
            issue = error.localizedDescription
        }
    }

    func edit(group: String? = nil, render: Bool = true, _ operation: (inout Workflow) throws -> Void) {
        var next = graph
        do { try operation(&next) } catch {
            issue = error.localizedDescription
            return
        }
        guard next != graph else { return }
        let now = CACurrentMediaTime()
        if group == nil || lastEdit?.key != group || now - (lastEdit?.time ?? 0) > 0.55 {
            past.append(graph)
            if past.count > 80 { past.removeFirst() }
        }
        lastEdit = group.map { ($0, now) }
        future.removeAll()
        apply(next, render: render)
    }
    private func apply(_ next: Workflow, render: Bool = true) {
        if let id = snapshotID, next.route(to: id) != graph.route(to: id) {
            queue.sync { finishSnapshot(nil) }
        }
        if let id = recordingID, next.route(to: id) != graph.route(to: id) {
            stopRecording()
            issue = "Recording stopped because its route changed."
        }
        if sending && next.publishingRoute != graph.publishingRoute {
            stopPublishing()
            issue = "Output route changed. Review the preview and publish again."
        }
        if !next.nodes.contains(where: { $0.kind == .camera }) || next.cameraID != graph.cameraID {
            generation += 1
            if running { stop() }
        }
        if next.cameraID != graph.cameraID {
            selected = next.cameraID ?? ""
            discover()
        }
        library.active = next
        if current == nil {
            focus = next.program ?? next.nodes.first?.id
            expanded = false
        }
        scheduleSave()
        if render { configure() }
    }
    func undo() {
        guard let before = past.popLast() else { return }
        future.append(graph)
        lastEdit = nil
        apply(before)
        if before.nodes.count != future.last?.nodes.count { fitRequest += 1 }
    }
    func redo() {
        guard let after = future.popLast() else { return }
        past.append(graph)
        lastEdit = nil
        apply(after)
        if after.nodes.count != past.last?.nodes.count { fitRequest += 1 }
    }
    func change(_ id: UUID, group: String? = nil, render: Bool = true, _ op: (inout Node) -> Void) {
        edit(group: group.map { id.uuidString + $0 }, render: render) { graph in
            guard let index = graph.nodes.firstIndex(where: { $0.id == id }) else { return }
            op(&graph.nodes[index])
        }
    }
    func add(_ kind: NodeKind, at point: CGPoint, into edge: Socket? = nil, copying other: Node? = nil) {
        var id: UUID?
        edit { g in
            id = try g.add(kind, at: point, into: edge, copying: other)
            if edge != nil { g.arrange() }
        }
        if let id {
            focus = id
            if edge != nil || kind == .watermark { fitRequest += 1 }
        }
    }
    func quickAdd(_ kind: NodeKind) {
        if kind == .camera, let existing = graph.nodes.first(where: { $0.kind == .camera }) {
            focus = existing.id
            fitRequest += 1
            return
        }
        var id: UUID?
        edit { id = try $0.quickAdd(kind, selected: focus) }
        if let id {
            focus = id
            fitRequest += 1
        }
    }
    func link(_ source: UUID?, to target: UUID, secondary: Bool = false) {
        edit { try $0.link(source, to: target, secondary: secondary) }
        focus = target
    }
    func readNow(_ id: UUID) {
        feeds.sync(graph, refresh: id)
        configure()
        objectWillChange.send()
    }
    func chooseJSON(_ id: UUID) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let bookmark = try url.bookmarkData(
                options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                includingResourceValuesForKeys: nil, relativeTo: nil)
            change(id) {
                $0.options.bookmark = bookmark
                $0.options.filename = url.lastPathComponent
                $0.options.paused = false
            }
            if feeds.status[id]?.error != nil { readNow(id) }
        } catch { issue = error.localizedDescription }
    }
    func remove(_ id: UUID) { edit { $0.remove(id) } }
    func arrange() {
        edit(render: false) { $0.arrange() }
        fitRequest += 1
    }
    func chooseImage(for id: UUID) {
        guard let node = graph.node(id), node.kind == .image || node.kind == .replaceBackground else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let image = load(url),
            let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else {
            issue = "Could not read that image."
            return
        }
        do {
            let asset = try store.saveImage(data)
            assets[asset] = image
            change(id) {
                $0.asset = asset
                $0.imageName = url.lastPathComponent
            }
        } catch { issue = error.localizedDescription }
    }

    func discover() {
        devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external, .builtInWideAngleCamera],
            mediaType: .video, position: .unspecified
        ).devices.filter {
            $0.localizedName != SharedFrameConfiguration.virtualCameraName
        }
        if !devices.contains(where: { $0.uniqueID == selected }) {
            selected =
                (devices.first { $0.localizedName.localizedCaseInsensitiveContains("logi") }
                ?? devices.first)?.uniqueID ?? ""
        }
    }
    private func load(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            src, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048,
            ] as CFDictionary)
    }
    func start() {
        guard !running else { return }
        issue = ""
        generation += 1
        let token = generation
        guard let device = devices.first(where: { $0.uniqueID == selected }) else { return }
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            DispatchQueue.main.async {
                guard token == self.generation else { return }
                guard allowed else {
                    self.issue = "Allow camera access in System Settings → Privacy & Security → Camera."
                    return
                }
                self.captureActivity = ProcessInfo.processInfo.beginActivity(
                    options: .userInitiatedAllowingIdleSystemSleep, reason: "Processing live camera video")
                self.running = true
                self.monitor.frames = [:]
                self.queue.async { self.connect(device, token: token) }
            }
        }
    }
    private func connect(_ device: AVCaptureDevice, token: Int) {
        do {
            let input = try AVCaptureDeviceInput(device: device)
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.setSampleBufferDelegate(self, queue: queue)
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            session.outputs.forEach(session.removeOutput)
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                throw CocoaError(.featureUnsupported)
            }
            session.addInput(input)
            if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
            guard session.canAddOutput(output) else {
                session.commitConfiguration()
                throw CocoaError(.featureUnsupported)
            }
            session.addOutput(output)
            session.commitConfiguration()
            lastFrame = CACurrentMediaTime()
            session.startRunning()
        } catch {
            DispatchQueue.main.async {
                guard token == self.generation else { return }
                self.stop()
                self.issue = error.localizedDescription
            }
        }
    }
    func stop() {
        stopCapture()
        configure()
    }
    private func stopCapture() {
        stopRecording()
        generation += 1
        running = false
        sending = false
        monitor.frames = [:]
        queue.sync {
            channel?.clear()
            channel = nil
            finishSnapshot(nil)
            if session.isRunning { session.stopRunning() }
            renderer.resetSegmentation()
        }
        if let captureActivity {
            ProcessInfo.processInfo.endActivity(captureActivity)
            self.captureActivity = nil
        }
        save()
    }
    func closeEditor() {
        // A pending permission request must not start a new capture after the editor closes.
        if !running { generation += 1 }
        queue.async {
            self.editorOpen = false
            if self.channel == nil && self.movie == nil { self.renderer.resetSegmentation() }
            // Release cached images after any preview already in flight has finished.
            DispatchQueue.main.async { self.monitor.frames = [:] }
        }
        if pendingSave != nil { save() }
    }
    func openEditor() {
        queue.async {
            self.editorOpen = true
            if !self.session.isRunning { self.display(CIImage(cgImage: Samples.scene), live: false) }
        }
    }
    func shutdown() {
        timer?.invalidate()
        countdowns.clear()
        feeds.cancel()
        stopCapture()
    }
    func stopPublishing() {
        queue.sync {
            channel?.clear()
            channel = nil
            if !editorOpen && movie == nil { renderer.resetSegmentation() }
        }
        sending = false
    }
    func toggleOutput() {
        if sending {
            stopPublishing()
            return
        }
        guard !previewOnly, running, routeReady else { return }
        do {
            let pipe = try FrameChannel()
            queue.sync { channel = pipe }
            issue = ""
            sending = true
        } catch { issue = "Shared camera unavailable. Check app group signing." }
    }

    // The main thread owns controls and bookmarks. Only the capture queue touches movie and photo.
    func chooseFolder(for id: UUID) {
        guard graph.node(id)?.kind.isFileOutput == true, recordingID != id else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose Folder"
        panel.message = "Choose where LensLayer saves this output."
        NSApp.activate()
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        do {
            let folder = try OutputFolder(directory: directory)
            change(id, render: false) { $0.folder = folder }
        } catch { issue = error.localizedDescription }
    }

    func ready(_ id: UUID?) -> Bool {
        guard let path = graph.path(to: id) else { return false }
        return !path.compactMap(graph.node).contains(where: images.blocks)
    }

    func canCapture(_ node: Node) -> Bool {
        guard ready(node.id) else { return false }
        if node.kind == .record { return running && recordingID == nil && finishingID == nil }
        return node.kind == .snapshot && snapshotID == nil
    }

    func captureFile(_ id: UUID) {
        guard let node = graph.node(id), canCapture(node) else { return }
        if node.folder == nil { chooseFolder(for: id) }
        guard let folder = graph.node(id)?.folder, canCapture(node) else { return }
        let video = node.kind == .record
        do {
            let file = try ExportFile(directory: folder.resolve(), movie: video)
            issue = ""
            if video {
                let writer = try MovieWriter(nodeID: id, file: file) { [weak self] in
                    DispatchQueue.main.async { self?.recordingFailed(id) }
                }
                startedRecording = Date()
                recordingID = id
                queue.sync { movie = writer }
            } else {
                snapshotID = id
                fileWork.enter()
                queue.async { [live = running, workflow = graph.id] in
                    self.photo = (id, file, workflow, live)
                    if !live { self.display(CIImage(cgImage: Samples.scene), live: false) }
                }
            }
        } catch {
            issue = "Could not start file output. " + error.localizedDescription
        }
    }

    private func recordingFailed(_ id: UUID) {
        guard recordingID == id else { return }
        stopRecording()
        issue = "Recording stopped because the video or file became unavailable."
    }

    func stopRecording() {
        guard let id = recordingID else { return }
        let writer = queue.sync {
            defer { movie = nil }
            return movie
        }
        recordingID = nil
        guard let writer else { return }
        finishingID = id
        let workflow = graph.id
        fileWork.enter()
        writer.finish { [weak self, fileWork] result in
            DispatchQueue.main.async {
                self?.finishingID = nil
                self?.fileCompleted(result, id: id, workflow: workflow)
            }
            fileWork.leave()
        }
    }

    private func fileCompleted(_ result: Result<URL, Error>, id: UUID, workflow: UUID) {
        switch result {
        case .success(let url):
            if graph.id == workflow, graph.node(id) != nil { savedFiles[id] = url }
        case .failure(let error):
            issue = "Could not save file. " + error.localizedDescription
        }
    }

    // Consume one full-resolution frame, even with the window closed or preview throttled.
    private func finishSnapshot(_ frame: CVPixelBuffer?) {
        guard let request = photo else { return }
        photo = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self, fileWork] in
            let result = Result { () throws -> URL in
                guard let frame else { throw FileOutputError("No snapshot frame available.") }
                try request.file.writePNG(frame)
                return request.file.url
            }
            DispatchQueue.main.async {
                self?.snapshotID = nil
                self?.fileCompleted(result, id: request.id, workflow: request.workflow)
            }
            fileWork.leave()
        }
    }

    func finishBeforeQuitting(_ completion: @escaping () -> Void) {
        shutdown()
        fileWork.notify(queue: .main, execute: completion)
    }

    private func refreshFocus() {
        queue.async { [focus] in
            self.previewID = focus
            if !self.session.isRunning { self.display(CIImage(cgImage: Samples.scene), live: false) }
        }
    }
    private func configure() {
        feeds.sync(graph)
        lastText = feeds.images
        countdowns.sync(graph)
        updateGraphics()
    }

    private func updateGraphics() {
        let graphics = lastText.merging(countdowns.images) { _, timer in timer }
        images = SourceImages(graph, assets: assets, text: graphics, previous: images)
        revision += 1
        pendingConfiguration?.cancel()
        let work = DispatchWorkItem { [weak self, graph, revision, focus, images] in
            guard let self else { return }
            self.configuredRevision = revision
            self.previewID = focus
            self.renderer.configure(graph, images: images)
            if !self.session.isRunning { self.display(CIImage(cgImage: Samples.scene), live: false) }
        }
        pendingConfiguration = work
        queue.async(execute: work)
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard session.isRunning, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = CACurrentMediaTime()
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        display(CIImage(cvPixelBuffer: buffer), live: true, time: time.isFinite ? time : lastFrame)
    }
    private func display(_ input: CIImage, live: Bool, time: Double = 0) {
        let now = CACurrentMediaTime()
        let preview = editorOpen
            && (!live || (now - lastPreview >= 1.0 / 15.5 && previewSlot.wait(timeout: .now()) == .success))
        let snapshot = photo?.live == live ? photo?.id : nil
        guard preview || channel != nil || snapshot != nil || (live && movie != nil) else { return }
        let frames = renderer.render(
            input, all: preview, live: live, publishing: channel != nil,
            recording: live ? movie?.nodeID : nil, snapshot: snapshot)
        if let snapshot { finishSnapshot(frames[snapshot]) }
        if live, let movie {
            if let buffer = frames[movie.nodeID] {
                movie.offer(buffer, at: time)
            } else {
                DispatchQueue.main.async { self.recordingFailed(movie.nodeID) }
            }
        }
        if live, let pipe = channel {
            // A failed render must never substitute the raw camera.
            let delivered = renderer.plan.program.flatMap { frames[$0] }.map(pipe.write) ?? false
            if !delivered {
                pipe.clear()
                channel = nil
                DispatchQueue.main.async {
                    self.sending = false
                    self.issue = "Output unavailable. Check the route and publish again."
                }
            }
        }
        guard preview else { return }
        lastPreview = now
        let images = renderer.previews(frames, focus: previewID)
        let token = configuredRevision
        DispatchQueue.main.async {
            defer { if live { self.previewSlot.signal() } }
            guard live == self.running, token == self.revision else { return }
            self.monitor.frames = images
        }
    }
}

final class Installer: NSObject, ObservableObject, OSSystemExtensionRequestDelegate {
    @Published var message = ""
    @Published var busy = false
    func request(remove: Bool = false) {
        let id = "com.jgerth.LensLayer.VirtualCameraExtension"
        let request =
            remove
            ? OSSystemExtensionRequest.deactivationRequest(forExtensionWithIdentifier: id, queue: .main)
            : OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: id, queue: .main)
        request.delegate = self
        busy = true
        message = "Waiting for macOS…"
        OSSystemExtensionManager.shared.submitRequest(request)
    }
    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        message = "Approve LensLayer in System Settings to continue."
    }
    func request(
        _ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension ext: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction { .replace }
    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result)
    {
        busy = false
        message = result == .completed ? "Camera configuration updated." : "Restart your Mac to complete setup."
    }
    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        busy = false
        message = error.localizedDescription
    }
}
