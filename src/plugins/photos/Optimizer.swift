import AVFoundation
import CoreLocation
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

struct CompressionPreset: Sendable {
    let title: String
    let symbol: String
    let photoTitle: String
    let videoTitle: String
    let batchTitle: String
    let photoProgressTitle: String
    let videoProgressTitle: String
    let photoQuality: Double
    let photoMaximumPixels: Int?
    let videoRenderLimit: CGSize
    let videoBitsPerPixel: Double
    let sourceRateFraction: Double

    static let all: [CompressionPreset] = [
        .init(
            title: String(localized: "More Detail"), symbol: "sparkles",
            photoTitle: String(localized: "Original Size"),
            videoTitle: String(localized: "Up to 1080p"),
            batchTitle: String(localized: "Full-resolution photos and up to 1080p video"),
            photoProgressTitle: "HEIC",
            videoProgressTitle: String(localized: "HEVC · up to 1080p"),
            photoQuality: 0.78,
            photoMaximumPixels: nil,
            videoRenderLimit: CGSize(width: 1920, height: 1080),
            videoBitsPerPixel: 0.065,
            sourceRateFraction: 0.65
        ),
        .init(
            title: String(localized: "Smaller Size"), symbol: "arrow.down.right.and.arrow.up.left",
            photoTitle: String(localized: "Up to 2560 px"),
            videoTitle: String(localized: "Up to 720p"),
            batchTitle: String(localized: "Photos up to 2560 px and videos up to 720p"),
            photoProgressTitle: String(localized: "HEIC · up to 2560 px"),
            videoProgressTitle: String(localized: "HEVC · up to 720p"),
            photoQuality: 0.60,
            photoMaximumPixels: 2560,
            videoRenderLimit: CGSize(width: 1280, height: 720),
            videoBitsPerPixel: 0.055,
            sourceRateFraction: 0.45
        )
    ]
}

enum Optimizer {
    enum Failure: LocalizedError {
        case unsupported
        case sourceUnavailable
        case imageEncoding
        case videoEncoding
        case unknownSize
        case save
        case unverifiedSave
        case stillStorage

        var errorDescription: String? {
            switch self {
            case .unsupported: return String(localized: "This file type isn’t supported.")
            case .sourceUnavailable: return String(localized: "Couldn’t load the original file from your library.")
            case .imageEncoding: return String(localized: "Couldn’t create an HEIC copy of the photo.")
            case .videoEncoding: return String(localized: "Couldn’t create an HEVC copy of the video.")
            case .unknownSize: return String(localized: "Size unknown")
            case .save: return String(localized: "Couldn’t save the copy to your library.")
            case .unverifiedSave: return String(localized: "Couldn’t verify saved copies")
            case .stillStorage: return String(localized: "Couldn’t save progress")
            }
        }
    }

    enum Stage: Sendable {
        case downloading(Double)
        case encoding
        case exporting(Double)
    }
    typealias Report = @MainActor @Sendable (Stage) -> Void

    struct InsufficientSavings: LocalizedError {
        let preset: CompressionPreset
        var errorDescription: String? {
            preset.videoRenderLimit.height > 720
                ? String(localized: "This copy would save less than 10%. Try 720p or keep the original.")
                : String(localized: "This copy would save less than 10%. Keep the original.")
        }
    }

    static func worthwhileVideo(original: Int, copy: Int) -> Bool {
        original > 0 && copy > 0 && Double(copy) <= Double(original) * 0.90
    }

    static func prepare(_ asset: PHAsset, originalBytes: Int?, preset: CompressionPreset, report: @escaping Report) async throws -> URL {
        try Task.checkCancellation()
        let suffix: String
        switch asset.mediaType {
        case .image: suffix = "heic"
        case .video: suffix = "mov"
        default: throw Failure.unsupported
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(suffix)
        do {
            if asset.mediaType == .image {
                let (data, orientation) = try await imageData(for: asset, report: report)
                try Task.checkCancellation()
                await report(.encoding)
                try encodePhoto(data, orientation: orientation, at: url, preset: preset)
            } else {
                let (video, audioMix) = try await videoAsset(for: asset, report: report)
                try Task.checkCancellation()
                let local = (video as? AVURLAsset)?.url
                guard let original = originalBytes ?? (try? local?.resourceValues(forKeys: [.fileSizeKey]).fileSize),
                      original > 0 else { throw Failure.unknownSize }
                await report(.encoding)
                try await encodeVideo(video, audioMix: audioMix, at: url, preset: preset, report: report)
                guard let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > 0 else {
                    throw Failure.videoEncoding
                }
                guard worthwhileVideo(original: original, copy: bytes) else { throw InsufficientSavings(preset: preset) }
            }
            try Task.checkCancellation()
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    static func supports(_ asset: PHAsset) -> Bool {
        guard !asset.mediaSubtypes.contains(.photoLive), !asset.representsBurst else { return false }
        let resources = PHAssetResource.assetResources(for: asset)
        return !resources.isEmpty && resources.allSatisfy {
            let type = UTType($0.uniformTypeIdentifier)
            return type?.conforms(to: .rawImage) != true && type?.conforms(to: .gif) != true
        }
    }

    static func prepareStill(_ asset: PHAsset, report: @escaping Report) async throws -> URL {
        guard isLivePhoto(asset), !asset.isHidden else {
            throw Failure.unsupported
        }
        try Task.checkCancellation()
        let (data, orientation) = try await imageData(for: asset, report: report)
        try Task.checkCancellation()
        await report(.encoding)
        return try writeStill(data, orientation: orientation, in: liveDirectory())
    }

    static func isLivePhoto(_ asset: PHAsset) -> Bool {
        asset.mediaType == .image && asset.mediaSubtypes.contains(.photoLive)
    }

    static func liveDirectory(create: Bool = true) throws -> URL {
        try localDirectory("LivePhotoStills", create: create)
    }

    static func localDirectory(_ name: String, create: Bool = true) throws -> URL {
        let manager = FileManager.default
        var url = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                  appropriateFor: nil, create: create)
            .appendingPathComponent(name, isDirectory: true)
        if create {
            try manager.createDirectory(at: url, withIntermediateDirectories: true,
                                        attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        }
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isExcludedFromBackupKey])
        guard values.isDirectory == true, values.isSymbolicLink == false else { throw Failure.stillStorage }
        if create, values.isExcludedFromBackup != true {
            var backup = URLResourceValues()
            backup.isExcludedFromBackup = true
            try url.setResourceValues(backup)
        }
        return url
    }

    static func checkStill(_ url: URL, bytes: Int) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard bytes > 0, values.isRegularFile == true, values.isSymbolicLink == false, values.fileSize == bytes else {
            throw Failure.stillStorage
        }
    }

    // The current still already contains the rendered edits. Copy its encoded bytes
    // directly and leave the paired movie out of the new Photos asset.
    static func writeStill(_ data: Data, orientation: CGImagePropertyOrientation, in directory: URL) throws -> URL {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) == 1, let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String), type.conforms(to: .image),
              !type.conforms(to: .rawImage), !type.conforms(to: .gif),
              let suffix = type.preferredFilenameExtension,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            throw Failure.unsupported
        }
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
        let stored = properties[kCGImagePropertyOrientation] as? UInt32 ?? CGImagePropertyOrientation.up.rawValue
        do {
            try Task.checkCancellation()
            if stored == orientation.rawValue {
                try data.write(to: url, options: .atomic)
            } else {
                // PhotoKit may supply the orientation separately from the file metadata.
                let options = [kCGImageDestinationOrientation: orientation.rawValue] as CFDictionary
                guard let destination = CGImageDestinationCreateWithURL(url as CFURL, identifier, 1, nil),
                      CGImageDestinationCopyImageSource(destination, source, options, nil) else {
                    throw Failure.sourceUnavailable
                }
            }
            try Task.checkCancellation()
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    static func save(_ url: URL, original: PHAsset) async throws -> String {
        let ids = try await saveCopies([(url, original)])
        guard let id = ids.first, !id.isEmpty else { throw Failure.save }
        return id
    }

    static func saveCopies(_ pairs: [(URL, PHAsset)]) async throws -> [String] {
        try Task.checkCancellation()
        var identifiers = [String]()
        try await PHPhotoLibrary.shared().performChanges {
            for (url, original) in pairs {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = original.creationDate
                request.location = original.location
                request.isFavorite = original.isFavorite
                request.addResource(with: original.mediaType == .video ? .video : .photo, fileURL: url, options: nil)
                if let id = request.placeholderForCreatedAsset?.localIdentifier { identifiers.append(id) }
            }
        }
        // The transaction has committed even if PhotoKit did not supply all identifiers.
        guard identifiers.count == pairs.count, !identifiers.contains("") else { return [""] }
        return identifiers
    }

    private static func imageData(for asset: PHAsset, report: @escaping Report) async throws -> (Data, CGImagePropertyOrientation) {
        let manager = PHImageManager.default()
        let stream = AsyncThrowingStream<(Data, CGImagePropertyOrientation), Error> { continuation in
            let options = PHImageRequestOptions()
            options.version = .current
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.progressHandler = { value, _, _, _ in
                Task { @MainActor in report(.downloading(value)) }
            }
            let id = manager.requestImageDataAndOrientation(for: asset, options: options) { data, _, orientation, info in
                if let error = info?[PHImageErrorKey] as? Error {
                    continuation.finish(throwing: error)
                } else if info?[PHImageCancelledKey] as? Bool == true {
                    continuation.finish(throwing: CancellationError())
                } else if info?[PHImageResultIsDegradedKey] as? Bool != true {
                    if let data { continuation.yield((data, orientation)) }
                    continuation.finish()
                }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { manager.cancelImageRequest(id) }
            }
        }
        var iterator = stream.makeAsyncIterator()
        let data = try await iterator.next()
        try Task.checkCancellation()
        guard let data else { throw Failure.sourceUnavailable }
        return data
    }

    private static func videoAsset(for asset: PHAsset, report: @escaping Report) async throws -> (AVAsset, AVAudioMix?) {
        let manager = PHImageManager.default()
        let stream = AsyncThrowingStream<(AVAsset, AVAudioMix?), Error> { continuation in
            let options = PHVideoRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.progressHandler = { value, _, _, _ in
                Task { @MainActor in report(.downloading(value)) }
            }
            let id = manager.requestAVAsset(forVideo: asset, options: options) { video, audioMix, info in
                if let error = info?[PHImageErrorKey] as? Error {
                    continuation.finish(throwing: error)
                } else if info?[PHImageCancelledKey] as? Bool == true {
                    continuation.finish(throwing: CancellationError())
                } else {
                    if let video { continuation.yield((video, audioMix)) }
                    continuation.finish()
                }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { manager.cancelImageRequest(id) }
            }
        }
        var iterator = stream.makeAsyncIterator()
        let video = try await iterator.next()
        try Task.checkCancellation()
        guard let video else { throw Failure.sourceUnavailable }
        return video
    }

    private static func encodePhoto(
        _ data: Data, orientation: CGImagePropertyOrientation, at url: URL, preset: CompressionPreset
    ) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw Failure.imageEncoding
        }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil) else {
            throw Failure.imageEncoding
        }

        let sourceProperties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
        let options: [String: Any] = [
            kCGImageDestinationLossyCompressionQuality as String: preset.photoQuality,
            kCGImagePropertyOrientation as String: orientation.rawValue
        ]
        let width = sourceProperties?[kCGImagePropertyPixelWidth as String] as? Int ?? 0
        let height = sourceProperties?[kCGImagePropertyPixelHeight as String] as? Int ?? 0
        if let maximumPixels = preset.photoMaximumPixels, max(width, height) > maximumPixels {
            let thumbnailOptions: [String: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways as String: true,
                kCGImageSourceThumbnailMaxPixelSize as String: maximumPixels
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, thumbnailOptions as CFDictionary) else {
                throw Failure.imageEncoding
            }
            var properties = sourceProperties ?? [:]
            properties.merge(options) { _, option in option }
            properties[kCGImagePropertyPixelWidth as String] = image.width
            properties[kCGImagePropertyPixelHeight as String] = image.height
            if var exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] {
                exif[kCGImagePropertyExifPixelXDimension as String] = image.width
                exif[kCGImagePropertyExifPixelYDimension as String] = image.height
                properties[kCGImagePropertyExifDictionary as String] = exif
            }
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        } else {
            CGImageDestinationAddImageFromSource(destination, source, index, options as CFDictionary)
        }

        try Task.checkCancellation()
        guard CGImageDestinationFinalize(destination) else { throw Failure.imageEncoding }
    }
}
