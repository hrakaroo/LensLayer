// Adapted from Emyn by Benedikt Terhechte (MIT).
// https://github.com/terhechte/Emyn — see THIRD_PARTY_LICENSE.txt for the original notice.
import CoreMediaIO
import CoreVideo
import Darwin
import Foundation
import IOKit.audio
import os.log


private let extensionFrameRate: Int32 = 30

private enum VirtualCameraIDs {
    static let device = UUID(uuidString: "b174c55a-2c22-4deb-9052-17a05b356104")!
    static let stream = UUID(uuidString: "9e2b5df6-4e04-4a3b-9445-c6749ad29aec")!
    static let legacyDevice = "com.jgerth.LensLayer.VirtualCamera"
}

final class LensLayerVirtualCameraDeviceSource: NSObject, CMIOExtensionDeviceSource {
    private(set) var device: CMIOExtensionDevice!

    private var streamSource: LensLayerVirtualCameraStreamSource!
    private var streamingCounter: UInt32 = 0
    private var timer: DispatchSourceTimer?
    private let timerQueue = DispatchQueue(
        label: "com.jgerth.LensLayer.VirtualCameraExtension.timer",
        qos: .userInteractive,
        autoreleaseFrequency: .workItem
    )

    private var videoDescription: CMFormatDescription!
    private var bufferPool: CVPixelBufferPool!
    private let bufferAuxAttributes: NSDictionary = [kCVPixelBufferPoolAllocationThresholdKey: 6]
    private var frameReader: FrameChannel?
    private let outputFrameSize = OutputFrameSize.p720
    private var outputAnchorNanoseconds: UInt64?
    private var sentFrameCount: UInt64 = 0

    init(localizedName: String) {
        super.init()
        frameReader = try? FrameChannel()

        device = CMIOExtensionDevice(
            localizedName: localizedName,
            deviceID: VirtualCameraIDs.device,
            legacyDeviceID: VirtualCameraIDs.legacyDevice,
            source: self
        )

        configureVideoOutput(for: outputFrameSize)

        let streamFormats = OutputFrameSize.allCases.map(Self.makeStreamFormat)
        streamSource = LensLayerVirtualCameraStreamSource(
            localizedName: "LensLayer Virtual Camera Video",
            streamID: VirtualCameraIDs.stream,
            streamFormats: streamFormats,
            activeFormatIndex: Self.formatIndex(for: outputFrameSize),
            device: device
        )

        do {
            try device.addStream(streamSource.stream)
        } catch {
            fatalError("Failed to add stream: \(error.localizedDescription)")
        }
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.deviceTransportType, .deviceModel]
    }

    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let deviceProperties = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) {
            deviceProperties.transportType = kIOAudioDeviceTransportTypeVirtual
        }
        if properties.contains(.deviceModel) {
            deviceProperties.model = "LensLayer Camera"
        }
        return deviceProperties
    }

    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {
    }

    func startStreaming() {
        guard bufferPool != nil else { return }

        streamingCounter += 1
        if streamingCounter > 1 {
            return
        }

        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: timerQueue)
        timer.schedule(deadline: .now(), repeating: 1.0 / Double(extensionFrameRate), leeway: .milliseconds(3))
        timer.setEventHandler { [weak self] in
            self?.sendFrame()
        }
        timer.resume()
        self.timer = timer
    }

    func stopStreaming() {
        if streamingCounter > 1 {
            streamingCounter -= 1
            return
        }

        streamingCounter = 0
        timer?.cancel()
        timer = nil
        timerQueue.sync { resetOutputTimeline() }
    }

    private func sendFrame() {
        if frameReader == nil {
            frameReader = try? FrameChannel()
        }

        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, bufferPool, bufferAuxAttributes, &buffer) == kCVReturnSuccess,
              let pixelBuffer = buffer else { return }
        if frameReader?.read(pixelBuffer) != true {
            drawFallbackFrame(into: pixelBuffer)
        }

        let hostTime = nextOutputHostTime()

        var sampleBuffer: CMSampleBuffer?
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: extensionFrameRate),
            presentationTimeStamp: CMTime(value: Int64(hostTime), timescale: Int32(NSEC_PER_SEC)),
            decodeTimeStamp: .invalid
        )

        let sampleStatus = CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: videoDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )

        guard sampleStatus == noErr, let sampleBuffer else {
            os_log(.error, "Could not create virtual camera sample buffer: %{public}d", sampleStatus)
            return
        }

        streamSource.stream.send(
            sampleBuffer,
            discontinuity: [],
            hostTimeInNanoseconds: hostTime
        )
    }

    /// Deterministic output timeline: anchored to the host clock once, each sent
    /// frame is placed exactly one frame duration after the previous one so the
    /// PTS cadence matches the declared constant frame rate.
    private func nextOutputHostTime() -> UInt64 {
        let anchor: UInt64
        if let outputAnchorNanoseconds {
            anchor = outputAnchorNanoseconds
        } else {
            anchor = UInt64(CMClockGetTime(CMClockGetHostTimeClock()).seconds * Double(NSEC_PER_SEC))
            outputAnchorNanoseconds = anchor
            sentFrameCount = 0
        }

        let hostTime = anchor + UInt64(
            Double(sentFrameCount) * (Double(NSEC_PER_SEC) / Double(extensionFrameRate))
        )
        sentFrameCount += 1
        return hostTime
    }

    private func resetOutputTimeline() {
        outputAnchorNanoseconds = nil
        sentFrameCount = 0
    }

    private func configureVideoOutput(for frameSize: OutputFrameSize) {
        resetOutputTimeline()

        CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: SharedFrameConfiguration.pixelFormat,
            width: Int32(frameSize.width),
            height: Int32(frameSize.height),
            extensions: nil,
            formatDescriptionOut: &videoDescription
        )

        let pixelBufferAttributes: NSDictionary = [
            kCVPixelBufferWidthKey: frameSize.width,
            kCVPixelBufferHeightKey: frameSize.height,
            kCVPixelBufferPixelFormatTypeKey: SharedFrameConfiguration.pixelFormat,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary
        ]
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, pixelBufferAttributes, &bufferPool)
    }

    private static func makeStreamFormat(for frameSize: OutputFrameSize) -> CMIOExtensionStreamFormat {
        var description: CMFormatDescription?
        CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: SharedFrameConfiguration.pixelFormat,
            width: Int32(frameSize.width),
            height: Int32(frameSize.height),
            extensions: nil,
            formatDescriptionOut: &description
        )

        return CMIOExtensionStreamFormat(
            formatDescription: description!,
            maxFrameDuration: CMTime(value: 1, timescale: extensionFrameRate),
            minFrameDuration: CMTime(value: 1, timescale: extensionFrameRate),
            validFrameDurations: nil
        )
    }

    private static func formatIndex(for frameSize: OutputFrameSize) -> Int {
        OutputFrameSize.allCases.firstIndex(of: frameSize) ?? 0
    }

    private func drawFallbackFrame(into pixelBuffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return
        }

        let count = CVPixelBufferGetBytesPerRow(pixelBuffer) * CVPixelBufferGetHeight(pixelBuffer)
        var black: UInt32 = 0xff000000
        memset_pattern4(baseAddress, &black, count)
    }
}

final class LensLayerVirtualCameraStreamSource: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!

    let device: CMIOExtensionDevice
    private let streamFormats: [CMIOExtensionStreamFormat]
    private var activeFormatIndex = 0

    init(
        localizedName: String,
        streamID: UUID,
        streamFormats: [CMIOExtensionStreamFormat],
        activeFormatIndex: Int,
        device: CMIOExtensionDevice
    ) {
        self.device = device
        self.streamFormats = streamFormats
        self.activeFormatIndex = activeFormatIndex
        super.init()
        stream = CMIOExtensionStream(
            localizedName: localizedName,
            streamID: streamID,
            direction: .source,
            clockType: .hostTime,
            source: self
        )
    }

    var formats: [CMIOExtensionStreamFormat] {
        streamFormats
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.streamActiveFormatIndex, .streamFrameDuration]
    }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let streamProperties = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) {
            streamProperties.activeFormatIndex = activeFormatIndex
        }
        if properties.contains(.streamFrameDuration) {
            streamProperties.frameDuration = CMTime(value: 1, timescale: extensionFrameRate)
        }
        return streamProperties
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {
        // Only a single fixed format is advertised.
    }

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        true
    }

    func startStream() throws {
        guard let deviceSource = device.source as? LensLayerVirtualCameraDeviceSource else {
            fatalError("Unexpected device source: \(String(describing: device.source))")
        }
        deviceSource.startStreaming()
    }

    func stopStream() throws {
        guard let deviceSource = device.source as? LensLayerVirtualCameraDeviceSource else {
            fatalError("Unexpected device source: \(String(describing: device.source))")
        }
        deviceSource.stopStreaming()
    }
}

final class LensLayerVirtualCameraProviderSource: NSObject, CMIOExtensionProviderSource {
    private(set) var provider: CMIOExtensionProvider!

    private var deviceSource: LensLayerVirtualCameraDeviceSource!

    init(clientQueue: DispatchQueue?) {
        super.init()
        provider = CMIOExtensionProvider(source: self, clientQueue: clientQueue)
        deviceSource = LensLayerVirtualCameraDeviceSource(localizedName: SharedFrameConfiguration.virtualCameraName)

        do {
            try provider.addDevice(deviceSource.device)
        } catch {
            fatalError("Failed to add device: \(error.localizedDescription)")
        }
    }

    func connect(to client: CMIOExtensionClient) throws {
    }

    func disconnect(from client: CMIOExtensionClient) {
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.providerName, .providerManufacturer]
    }

    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let providerProperties = CMIOExtensionProviderProperties(dictionary: [:])
        if properties.contains(.providerName) {
            providerProperties.name = "LensLayer"
        }
        if properties.contains(.providerManufacturer) {
            providerProperties.manufacturer = "LensLayer"
        }
        return providerProperties
    }

    func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {
    }
}