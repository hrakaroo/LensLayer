import AVFoundation
import AppKit
import CoreImage

private final class LeftHalfMask: PersonSegmenting {
    func mask(for frame: CVPixelBuffer) -> CIImage? {
        let face = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 360))
        let room = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        return face.composited(over: room)
    }
}

private func checkRecording(_ url: URL) {
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        defer { done.signal() }
        do {
            let movie = AVURLAsset(url: url)
            let tracks = try await movie.load(.tracks)
            let duration = try await movie.load(.duration)
            precondition(tracks.count == 1 && tracks[0].mediaType == .video)
            let formats = try await tracks[0].load(.formatDescriptions)
            precondition(CMFormatDescriptionGetMediaSubType(formats[0]) == kCMVideoCodecType_H264)
            precondition((0.93...1.08).contains(duration.seconds), "Recording duration \(duration.seconds)")
            let generator = AVAssetImageGenerator(asset: movie)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            for (tick, light) in [(4, false), (23, true)] {
                let (frame, _) = try await generator.image(at: CMTime(value: Int64(tick), timescale: 30))
                precondition(frame.width == 1280 && frame.height == 720)
                var rgba = [UInt8](repeating: 0, count: 4)
                CIContext().render(
                    CIImage(cgImage: frame), toBitmap: &rgba, rowBytes: 4,
                    bounds: CGRect(x: 640, y: 360, width: 1, height: 1), format: .RGBA8,
                    colorSpace: CGColorSpaceCreateDeviceRGB())
                precondition(light ? rgba[0] > 235 : rgba[0] < 20)
            }
        } catch { fatalError("Could not read back recording: \(error)") }
    }
    precondition(done.wait(timeout: .now() + 12) == .success)
}

func testVideoTools() throws {
    let directory = root.appendingPathComponent("video-output")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let folder = try OutputFolder(directory: directory)
    let camera = Node(.camera, at: .zero)
    var crop = Node(.cropZoom, at: .zero, from: camera.id)
    var color = Node(.colorCorrection, at: .zero, from: crop.id)
    var record = Node(.record, at: .zero, from: color.id)
    var snapshot = Node(.snapshot, at: .zero, from: color.id)
    let out = Node(.output, at: .zero, from: camera.id)
    record.folder = folder
    snapshot.folder = folder
    let renderer = Renderer { _ in LeftHalfMask() }
    let white = CIImage(color: .white).cropped(to: renderer.bounds)
    let black = CIImage(color: .black).cropped(to: renderer.bounds)
    let left = white.cropped(to: CGRect(x: 0, y: 0, width: 640, height: 720)).composited(over: black)
    func graph() -> Workflow {
        Workflow(name: "Output test", nodes: [camera, crop, color, record, snapshot, out])
    }
    func frames(_ source: CIImage) -> [UUID: CVPixelBuffer] {
        renderer.configure(graph(), images: SourceImages())
        return renderer.render(source, all: false, recording: record.id, snapshot: snapshot.id)
    }
    let neutral = frames(left)
    precondition(neutral[record.id] === neutral[camera.id] && neutral[snapshot.id] === neutral[out.id])
    crop.framing.zoom = 2
    crop.framing.x = 1
    let split = frames(left)
    precondition(pixel(split[record.id]!, 300, 360) < 10 && pixel(split[out.id]!, 300, 360) > 245)
    precondition(split[record.id] === split[snapshot.id])
    let movieOnly = renderer.render(left, all: false, publishing: false, recording: record.id)
    precondition(movieOnly[record.id] != nil && movieOnly[snapshot.id] == nil && movieOnly[out.id] == nil)
    let top = white.cropped(to: CGRect(x: 0, y: 360, width: 1280, height: 360)).composited(over: black)
    crop.framing.y = 0
    precondition(pixel(frames(top)[record.id]!, 640, 530) > 245)
    crop.framing.y = 1
    precondition(pixel(frames(top)[record.id]!, 640, 160) < 10)
    crop.framing.enabled = false
    color.correction.brightness = 0.2
    precondition(pixel(frames(black)[record.id]!, 400, 100) > 40)
    color.correction.enabled = false
    let bypass = frames(left)
    precondition(bypass[record.id] === bypass[camera.id])
    color.correction = ColorSettings(warmth: 1)
    let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: renderer.bounds)
    let warm = frames(gray)
    precondition(pixel(warm[record.id]!, 640, 360) < pixel(warm[out.id]!, 640, 360))
    color.correction = ColorSettings(contrast: 0)
    let flat = frames(left)[record.id]!
    precondition(abs(pixel(flat, 120, 200) - pixel(flat, 980, 200)) < 3)
    color.correction = ColorSettings(saturation: 0)
    let red = CIImage(color: .red).cropped(to: renderer.bounds)
    precondition(pixel(frames(red)[record.id]!, 50, 100) > 10)

    // Crop the right half of the camera, then flip. No part of the left-hand mask should survive.
    color.color = nil
    crop.framing.enabled = true
    var masked = graph()
    _ = try masked.add(.mirror, at: .zero, into: Socket(node: record.id))
    let wallpaper = try masked.add(.replaceBackground, at: .zero, into: Socket(node: record.id))
    let photo = UUID()
    masked.nodes[masked.nodes.count - 1].asset = photo
    let dark = renderer.context.createCGImage(black, from: renderer.bounds)!
    renderer.configure(masked, images: SourceImages(masked, assets: [photo: dark]))
    let result = renderer.render(white, all: false, recording: record.id)
    precondition(pixel(result[wallpaper]!, 1100, 300) < 8 && pixel(result[out.id]!, 1100, 300) > 245)
    renderer.configure(masked, images: SourceImages(masked, assets: [:]))
    let missing = renderer.render(white, all: false, recording: record.id)
    precondition(missing[record.id] == nil && missing[out.id] != nil)
    try masked.validate()

    var flow = Workflow.starter()
    let slot = flow.nodes[1].id
    let adjustment = try flow.quickAdd(.colorCorrection, selected: flow.program)
    let framing = try flow.add(.cropZoom, at: .zero, into: Socket(node: adjustment))
    let fork = try flow.quickAdd(.record, selected: flow.program)
    precondition(flow.node(slot)?.input == adjustment && flow.node(adjustment)?.input == framing)
    precondition(flow.node(fork)?.input == slot && flow.outputs.count == 1)
    fails(.port) { _ = try flow.add(.cropZoom, at: .zero, into: Socket(node: slot, secondary: true)) }
    fails(.port) { try flow.link(fork, to: slot) }
    let route = flow.publishingRoute
    let tap = try flow.add(.snapshot, at: .zero, into: Socket(node: slot))
    let take = try flow.add(.record, at: .zero, into: Socket(node: flow.program!))
    precondition(flow.node(tap)?.input == adjustment && flow.node(take)?.input == slot)
    precondition(flow.publishingRoute == route)
    fails(.port) { _ = try flow.add(.snapshot, at: .zero, into: Socket(node: slot, secondary: true)) }
    try flow.validate()
    let recording = flow.route(to: fork)
    try flow.link(adjustment, to: fork)
    precondition(flow.publishingRoute == route && flow.route(to: fork) != recording)
    var invalid = graph()
    invalid.nodes[1].framing.zoom = 0
    fails(.damaged) { try invalid.validate() }
    invalid = graph()
    invalid.nodes[2].correction.warmth = 8
    fails(.damaged) { try invalid.validate() }

    let store = WorkflowStore(directory: directory.appendingPathComponent("library"))
    let saved = Library(graph())
    try store.save(saved)
    let loaded = try store.load(legacyStyle: nil)
    precondition(loaded == saved)
    precondition(!FileManager.default.fileExists(atPath:
        store.directory.appendingPathComponent("Workflows-before-1.2.0.json").path))
    let studio = Studio(store: store)
    studio.closeEditor()
    studio.captureFile(record.id)
    precondition(studio.recordingID == nil)
    studio.captureFile(snapshot.id)
    waitUntil("Snapshot could not be written") { studio.snapshotID == nil }
    guard let png = studio.savedFiles[snapshot.id], let photo = CIImage(contentsOf: png) else {
        fatalError("Missing snapshot: \(studio.issue)")
    }
    precondition(photo.extent == renderer.bounds && png.pathExtension == "png")
    studio.captureFile(snapshot.id)
    waitUntil("Second snapshot did not finish") { studio.snapshotID == nil }
    precondition(png != studio.savedFiles[snapshot.id] && studio.monitor.frames.isEmpty)
    studio.shutdown()
    print("PASS • crop, zoom, color controls, mask alignment, independent branches, bookmarks and PNGs")

    let file = try ExportFile(directory: directory, movie: true)
    let writer = try MovieWriter(nodeID: record.id, file: file) { fatalError("Movie encoder failed") }
    let darkFrame = frames(black)[record.id]!
    let lightFrame = frames(white)[record.id]!
    let channel = try FrameChannel(url: directory.appendingPathComponent("test.bgra"))
    let receiver = frames(black)[out.id]!
    for tick in 0..<30 {
        let frame = tick < 15 ? darkFrame : lightFrame
        precondition(writer.offer(frame, at: 10 + Double(tick) / 30))
        precondition(channel.write(split[out.id]!) && channel.read(receiver))
        precondition(pixel(receiver, 200, 300) > 245 && pixel(receiver, 900, 300) < 10)
        Thread.sleep(forTimeInterval: 1.0 / 30)
    }
    let done = DispatchSemaphore(value: 0)
    writer.finish { result in
        if case .failure(let error) = result { fatalError("Movie did not finalize: \(error)") }
        done.signal()
    }
    precondition(done.wait(timeout: .now() + 10) == .success)
    checkRecording(file.url)
    let empty = try MovieWriter(nodeID: record.id, file: ExportFile(directory: directory, movie: true)) {}
    empty.finish { result in
        if case .success = result { fatalError("Unexpected empty movie") }
        done.signal()
    }
    precondition(done.wait(timeout: .now() + 5) == .success)
    print("PASS • H.264 MP4 playback, video only, timing, separate camera output and empty recording")
}
