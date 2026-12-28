import Photos
import UIKit
import Vision
import CoreML

enum FrameSearch {
    private struct Appearance {
        let print: VNFeaturePrintObservation
        let colors: [UInt8]
    }

    struct Result {
        var groups = [[Media]]()
        var skipped = 0
        var examined = 0
    }

    static func run(_ items: [Media], progress: @escaping @MainActor (Int, Int) -> Void) async -> Result {
        let windows = FrameSeries.candidates(items)
        let total = windows.reduce(0) { $0 + $1.count }
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        var result = Result()
        var processed = 0
        var lastUpdate = ContinuousClock.now
        await progress(0, total)
        for window in windows {
            var frames = [(Media, Appearance)]()
            for item in window {
                guard !Task.isCancelled else { return Result() }
                let observation = autoreleasepool { feature(for: item, options: options) }
                if let observation { frames.append((item, observation)) }
                else { result.skipped += 1 }
                processed += 1
                result.examined = processed
                if ContinuousClock.now - lastUpdate > .milliseconds(300) {
                    await progress(processed, total)
                    lastUpdate = .now
                }
            }
            result.groups.append(contentsOf: FrameSeries.groups(frames, match: similar))
        }
        result.groups.reverse()
        return result
    }

    // Runs off the main actor. Decode only a local preview and retain no pixels between calls.
    private static func feature(for item: Media, options: PHImageRequestOptions) -> Appearance? {
        guard let asset = item.asset, !asset.isHidden, asset.modificationDate == item.modified else { return nil }
        var preview: UIImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 384, height: 384),
            contentMode: .aspectFit, options: options) { image, _ in preview = image }
        guard let preview, let pixels = preview.cgImage,
              let image = CIImage(image: preview, options: [.applyOrientationProperty: true]) else { return nil }
        // Independent spatial check for similar feature prints of different compositions.
        let side = 12
        guard let grid = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                   bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = grid.data else { return nil }
        grid.interpolationQuality = .high
        grid.draw(pixels, in: CGRect(x: 0, y: 0, width: side, height: side))
        let colors = withExtendedLifetime(grid) {
            Array(UnsafeRawBufferPointer(start: data, count: side * side * 4))
        }
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = VNGenerateImageFeaturePrintRequestRevision2
        request.imageCropAndScaleOption = .scaleFit
        #if targetEnvironment(simulator)
        // The simulator may advertise GPU inference without an available Espresso context.
        for device in MLComputeDevice.allComputeDevices {
            if case .cpu = device {
                request.setComputeDevice(device, for: .main)
                break
            }
        }
        #endif
        do {
            try VNImageRequestHandler(ciImage: image, options: [:]).perform([request])
            guard let observation = request.results?.first as? VNFeaturePrintObservation else { return nil }
            return Appearance(print: observation, colors: colors)
        } catch { return nil }
    }

    private static func similar(_ a: Appearance, _ b: Appearance) -> Bool {
        var distance: Float = 0
        do { try a.print.computeDistance(&distance, to: b.print) } catch { return false }
        // Conservative heuristic for Vision revision 2, not a probability.
        guard distance.isFinite, distance < 0.35 else { return false }
        let difference = zip(a.colors, b.colors).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        let channels = a.colors.count / 4 * 3
        return Double(difference) / Double(channels * 255) < 0.12
    }
}
