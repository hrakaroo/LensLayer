import AVFoundation
import CoreImage
import Foundation

struct FileOutputError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension OutputFolder {
    init(directory: URL) throws {
        self.init(
            name: directory.lastPathComponent,
            bookmark: try directory.bookmarkData(
                options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil))
    }

    func resolve() throws -> URL {
        var stale = false
        let directory = try URL(
            resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
            relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale else { throw FileOutputError("Choose the output folder again.") }
        return directory
    }
}

/// Keep the user's folder grant alive until the PNG is saved or the movie is finalized.
final class ExportFile {
    let url: URL
    private let directory: URL
    private let scoped: Bool

    init(directory: URL, movie: Bool, date: Date = Date()) throws {
        self.directory = directory
        scoped = directory.startAccessingSecurityScopedResource()
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let suffix = UUID().uuidString.prefix(8)
        let filename = "LensLayer \(stamp.string(from: date)) \(suffix)"
        url = directory.appendingPathComponent(filename).appendingPathExtension(movie ? "mp4" : "png")
        guard (try? directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
            FileManager.default.isWritableFile(atPath: directory.path) else {
            throw FileOutputError("Can't write to this folder. Choose another folder.")
        }
    }

    deinit { if scoped { directory.stopAccessingSecurityScopedResource() } }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    func writePNG(_ frame: CVPixelBuffer) throws {
        guard let data = Self.context.pngRepresentation(
            of: CIImage(cvPixelBuffer: frame), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        else { throw FileOutputError("Could not encode this frame as a PNG.") }
        try data.write(to: url, options: .withoutOverwriting)
    }
}

/// One video-only writer per take. The capture queue offers frames without waiting for disk or encoder.
final class MovieWriter {
    let nodeID: UUID
    let file: ExportFile
    private let writer: AVAssetWriter
    private let append: (CVPixelBuffer, CMTime) throws -> Bool
    private let finishInput: () -> Void
    private let queue = DispatchQueue(label: "LensLayer.movie", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 4)
    private let onFailure: () -> Void
    // Accessed on the writer queue only.
    private var start: Double?
    private var lastTick: Int64 = -1
    private var failed = false

    init(nodeID: UUID, file: ExportFile, onFailure: @escaping () -> Void) throws {
        self.nodeID = nodeID
        self.file = file
        self.onFailure = onFailure
        writer = try AVAssetWriter(outputURL: file.url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 1280, AVVideoHeightKey: 720,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 4_000_000, AVVideoExpectedSourceFrameRateKey: 30,
                AVVideoMaxKeyFrameIntervalKey: 60, AVVideoAllowFrameReorderingKey: false,
            ],
        ])
        guard writer.canAdd(input) else { throw FileOutputError("The H.264 encoder is unavailable.") }
        if #available(macOS 26, *) {
            let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: nil)
            append = { frame, time in
                // Rendered buffers are immutable once handed to any destination.
                try receiver.appendImmediately(CVReadOnlyPixelBuffer(unsafeBuffer: frame), with: time)
            }
            finishInput = { receiver.finish() }
            try writer.start()
        } else {
            input.expectsMediaDataInRealTime = true
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
            writer.add(input)
            append = { frame, time in
                guard input.isReadyForMoreMediaData else { return false }
                guard adaptor.append(frame, withPresentationTime: time) else {
                    throw FileOutputError("Could not encode a frame.")
                }
                return true
            }
            finishInput = { input.markAsFinished() }
            guard writer.startWriting() else {
                throw writer.error ?? FileOutputError("Could not start recording.")
            }
        }
        writer.startSession(atSourceTime: .zero)
    }

    @discardableResult
    func offer(_ frame: CVPixelBuffer, at seconds: Double) -> Bool {
        guard seconds.isFinite, slots.wait(timeout: .now()) == .success else { return false }
        queue.async { [self] in
            defer { slots.signal() }
            guard !failed else { return }
            guard writer.status == .writing else { fail(); return }

            // Cap faster cameras at 30 fps. Preserve elapsed time across dropped or late frames.
            let tick = Int64(((seconds - (start ?? seconds)) * 30).rounded())
            guard tick > lastTick else { return }
            do {
                if try append(frame, CMTime(value: tick, timescale: 30)) {
                    if start == nil { start = seconds }
                    lastTick = tick
                }
            } catch { fail() }
        }
        return true
    }

    private func fail() {
        failed = true
        onFailure()
    }

    // Called once after detaching from capture. Finish behind all accepted frames.
    func finish(_ completion: @escaping (Result<URL, Error>) -> Void) {
        queue.async { [self] in
            guard !failed, writer.status == .writing, lastTick >= 0 else {
                let error = writer.error ?? FileOutputError(
                    failed ? "Could not encode the recording." : "No frames received. No recording saved.")
                if writer.status == .writing { writer.cancelWriting() }
                completion(.failure(error))
                return
            }
            writer.endSession(atSourceTime: CMTime(value: lastTick + 1, timescale: 30))
            finishInput()
            writer.finishWriting { [self] in
                if writer.status == .completed { completion(.success(file.url)) }
                else { completion(.failure(writer.error ?? FileOutputError("Could not finish recording."))) }
            }
        }
    }
}
