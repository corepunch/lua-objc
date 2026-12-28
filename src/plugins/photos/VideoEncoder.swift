import AVFoundation
import VideoToolbox

extension CompressionPreset {
    func videoBitRate(size: CGSize, frameRate: Float, sourceRate: Float) -> Int {
        let fps = frameRate.isFinite && frameRate > 0 ? Double(frameRate) : 30
        let pixelsPerSecond = size.width * size.height * min(60, max(24, fps))
        let target = pixelsPerSecond * videoBitsPerPixel
        let sourceLimit = sourceRate.isFinite && sourceRate > 0 ? Double(sourceRate) * sourceRateFraction : target
        // Avoid starving a high-resolution picture when the input is already unusually small.
        return Int(max(128_000, pixelsPerSecond * 0.022, min(target, sourceLimit)))
    }
}

extension Optimizer {
    // A resolution-only export preset can pass an existing HEVC track through unchanged.
    // Feed decoded frames to the encoder even at the original resolution.
    static func encodeVideo(_ video: AVAsset, audioMix: AVAudioMix?, at url: URL, preset: CompressionPreset,
                            report: @escaping Report = { _ in }) async throws {
        try Task.checkCancellation()
        let duration = try await video.load(.duration)
        guard duration.isNumeric, duration.seconds > 0 else { throw Failure.videoEncoding }
        let videoTracks = try await video.loadTracks(withMediaType: .video)
        let audioTracks = try await video.loadTracks(withMediaType: .audio)
        var channels = [try await videoChannel(video, tracks: videoTracks, preset: preset)]
        if !audioTracks.isEmpty {
            channels.append(try await audioChannel(audioTracks, mix: audioMix))
        }

        try Task.checkCancellation()
        let reader = try AVAssetReader(asset: video)
        // AVAssetWriter can leave a sibling scratch file behind when cancelled.
        // Publish the movie only once all tracks have finished successfully.
        let directory = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let movie = directory.appendingPathComponent(url.lastPathComponent)
        let writer = try AVAssetWriter(outputURL: movie, fileType: .mov)
        writer.shouldOptimizeForNetworkUse = true
        let transfers = try channels.map {
            try $0.connect(reader: reader, writer: writer, duration: duration.seconds, report: report)
        }
        defer {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
        }
        if #available(iOS 26, macOS 26, *) {
            try reader.start()
            try writer.start()
        } else {
            guard reader.startReading() else { throw reader.error ?? Failure.videoEncoding }
            guard writer.startWriting() else { throw writer.error ?? Failure.videoEncoding }
        }
        writer.startSession(atSourceTime: .zero)

        try await withThrowingTaskGroup(of: Void.self) { group in
            for transfer in transfers { group.addTask { try await transfer() } }
            for try await _ in group {}
        }
        try Task.checkCancellation()
        guard reader.status == .completed else { throw reader.error ?? Failure.videoEncoding }
        writer.endSession(atSourceTime: duration)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.videoEncoding }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: movie, to: url)
        await report(.exporting(1))
    }

    private static func videoChannel(_ video: AVAsset, tracks: [AVAssetTrack], preset: CompressionPreset) async throws -> Channel {
        guard let track = tracks.first else { throw Failure.videoEncoding }
        let (natural, transform, fps, rate) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate)
        let description = try await track.load(.formatDescriptions).first
        let hdr = try await track.load(.mediaCharacteristics).contains(.containsHDRVideo)
        let format = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let pixelSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
        let output: AVAssetReaderOutput
        let size: CGSize
        let orientation: CGAffineTransform
        if tracks.count == 1 {
            output = AVAssetReaderTrackOutput(track: track, outputSettings: pixelSettings)
            size = natural
            orientation = transform
        } else {
            let composition = try await AVVideoComposition.videoComposition(withPropertiesOf: video)
            let composed = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: pixelSettings)
            composed.videoComposition = composition
            output = composed
            size = composition.renderSize
            orientation = .identity
        }
        guard size.width >= 2, size.height >= 2 else { throw Failure.videoEncoding }
        let limit = preset.videoRenderLimit
        let scale = min(1, limit.width / max(size.width, size.height), limit.height / min(size.width, size.height))
        let encoded = CGSize(width: max(2, (size.width * scale / 2).rounded() * 2),
                             height: max(2, (size.height * scale / 2).rounded() * 2))
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: preset.videoBitRate(size: encoded, frameRate: fps, sourceRate: rate),
            AVVideoProfileLevelKey: hdr ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel
        ]
        var settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: Int(encoded.width), AVVideoHeightKey: Int(encoded.height),
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect, AVVideoCompressionPropertiesKey: compression
        ]
        if let description,
           let primaries = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries),
           let transfer = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_TransferFunction),
           let matrix = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) {
            settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: primaries,
                AVVideoTransferFunctionKey: transfer, AVVideoYCbCrMatrixKey: matrix]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let bounds = CGRect(origin: .zero, size: encoded).applying(orientation).standardized
        input.transform = orientation.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
        return Channel(output: output, input: input)
    }

    private static func audioChannel(_ tracks: [AVAssetTrack], mix: AVAudioMix?) async throws -> Channel {
        // Keep the original audio packets when no edits or mixing are needed.
        if tracks.count == 1, mix == nil, let format = try await tracks[0].load(.formatDescriptions).first {
            return Channel(output: AVAssetReaderTrackOutput(track: tracks[0], outputSettings: nil),
                           input: AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: format))
        }
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2
        ])
        output.audioMix = mix
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000
        ])
        return Channel(output: output, input: input)
    }

    // Each channel has one consumer. The legacy AVFoundation callbacks access its
    // input and output on a single serial queue after setup is complete.
    private final class Channel: @unchecked Sendable {
        let output: AVAssetReaderOutput
        let input: AVAssetWriterInput

        init(output: AVAssetReaderOutput, input: AVAssetWriterInput) {
            self.output = output
            self.input = input
        }

        func connect(reader: AVAssetReader, writer: AVAssetWriter, duration: Double,
                     report: @escaping Report) throws -> () async throws -> Void {
            guard reader.canAdd(output), writer.canAdd(input) else { throw Failure.videoEncoding }
            if #available(iOS 26, macOS 26, *) {
                let source = reader.outputProvider(for: output)
                let destination = writer.inputReceiver(for: input)
                let isVideo = input.mediaType == .video
                return {
                    defer { destination.finish() }
                    var lastUpdate = ContinuousClock.now
                    while let sample = try await source.next() {
                        try Task.checkCancellation()
                        try await destination.append(sample)
                        if isVideo, ContinuousClock.now - lastUpdate >= .milliseconds(200) {
                            await report(.exporting(min(1, max(0, sample.presentationTimeStamp.seconds / duration))))
                            lastUpdate = .now
                        }
                    }
                }
            }
            output.alwaysCopiesSampleData = false
            reader.add(output)
            writer.add(input)
            return { try await self.transfer(duration: duration, report: report) }
        }

        private func transfer(duration: Double, report: @escaping Report) async throws {
            let queue = DispatchQueue(label: "video.export." + input.mediaType.rawValue)
            let times = AsyncThrowingStream<Double, Error>(bufferingPolicy: .bufferingNewest(1)) { continuation in
                input.requestMediaDataWhenReady(on: queue) { [weak self] in
                    guard let self else { continuation.finish(throwing: Failure.videoEncoding); return }
                    while self.input.isReadyForMoreMediaData {
                        guard let sample = autoreleasepool(invoking: { self.output.copyNextSampleBuffer() }) else {
                            self.input.markAsFinished()
                            continuation.finish()
                            return
                        }
                        guard self.input.append(sample) else { continuation.finish(throwing: Failure.videoEncoding); return }
                        if case .terminated = continuation.yield(sample.presentationTimeStamp.seconds) { return }
                    }
                }
            }
            var lastUpdate = ContinuousClock.now
            for try await time in times {
                if input.mediaType == .video, time.isFinite, ContinuousClock.now - lastUpdate >= .milliseconds(200) {
                    await report(.exporting(min(1, max(0, time / duration))))
                    lastUpdate = .now
                }
            }
            try Task.checkCancellation()
        }
    }
}
