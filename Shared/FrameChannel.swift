import Foundation
import CoreVideo
import Darwin

enum OutputFrameSize: CaseIterable {
    case p720
    var width: Int { 1280 }
    var height: Int { 720 }
}

enum SharedFrameConfiguration {
    static let group = "9TM4RK3AS3.com.jgerth.LensLayer"
    static let virtualCameraName = "LensLayer Virtual Camera"
    static let pixelFormat = kCVPixelFormatType_32BGRA
}

// One shared, replaceable frame. Both processes take a file lock before touching it.
final class FrameChannel {
    private let fd: Int32
    private let memory: UnsafeMutableRawPointer
    private static let length = 8 + 1280 * 720 * 4
    init(url: URL? = nil) throws {
        guard let file = url ?? FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SharedFrameConfiguration.group
        )?.appendingPathComponent("live.bgra") else { throw CocoaError(.fileNoSuchFile) }
        let handle = open(file.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard handle >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        guard ftruncate(handle, off_t(Self.length)) == 0,
              let ptr = mmap(nil, Self.length, PROT_READ | PROT_WRITE, MAP_SHARED, handle, 0),
              ptr != MAP_FAILED else {
            close(handle)
            throw CocoaError(.fileWriteUnknown)
        }
        fd = handle
        memory = ptr
    }
    deinit { munmap(memory, Self.length); close(fd) }

    func clear() {
        guard flock(fd, LOCK_EX) == 0 else { return }
        memset(memory, 0, Self.length)
        flock(fd, LOCK_UN)
    }

    func read(_ buffer: CVPixelBuffer) -> Bool { transfer(buffer, writing: false) }
    func write(_ buffer: CVPixelBuffer) -> Bool { transfer(buffer, writing: true) }

    private func transfer(_ buffer: CVPixelBuffer, writing: Bool) -> Bool {
        guard CVPixelBufferGetWidth(buffer) == 1280, CVPixelBufferGetHeight(buffer) == 720,
              CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              flock(fd, writing ? LOCK_EX : LOCK_SH) == 0 else { return false }
        defer { flock(fd, LOCK_UN) }
        let now = Date.timeIntervalSinceReferenceDate
        let age = now - memory.load(as: Double.self)
        if !writing && !(0..<0.5).contains(age) { return false }
        let flags: CVPixelBufferLockFlags = writing ? .readOnly : []
        guard CVPixelBufferLockBaseAddress(buffer, flags) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, flags) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return false }
        if writing { memory.storeBytes(of: 0.0, as: Double.self) }
        for y in 0..<720 {
            let local = base + y * CVPixelBufferGetBytesPerRow(buffer)
            let shared = memory + 8 + y * 5120
            if writing { memcpy(shared, local, 5120) } else { memcpy(local, shared, 5120) }
        }
        if writing { memory.storeBytes(of: now, as: Double.self) }
        return true
    }
}
