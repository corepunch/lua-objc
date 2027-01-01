import Photos
import UIKit
import Vision
import CoreML

enum FrameSearch {
    private struct Appearance {
        let print: VNFeaturePrintObservation
        let colors: [UInt8]
    }

    /// What was found since the last report. Every photo from `before` on is done.
    struct Progress {
        var groups = [[Media]]()
        var skipped = 0
        var checked = 0
        let total: Int
        var before: Date?
        var done = false
    }

    /// Newest photos first. Groups are reported as they are found, so the
    /// person can go through them while the rest is compared.
    static func run(_ items: [Media], report: @escaping @MainActor (Progress) -> Void) async {
        let windows = FrameSeries.candidates(items)
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        var progress = Progress(total: windows.reduce(0) { $0 + $1.count })
        var lastReport = ContinuousClock.now
        await report(progress)
        for window in windows.reversed() {
            var frames = [(Media, Appearance)]()
            for item in window {
                guard !Task.isCancelled else { return }
                let observation = autoreleasepool { feature(for: item, options: options) }
                if let observation { frames.append((item, observation)) }
                else { progress.skipped += 1 }
                progress.checked += 1
            }
            progress.groups.append(contentsOf: FrameSeries.groups(frames, match: similar).reversed())
            progress.before = window.first?.date
            if ContinuousClock.now - lastReport > .milliseconds(500) {
                await report(progress)
                progress.groups.removeAll()
                progress.skipped = 0
                lastReport = .now
            }
        }
        guard !Task.isCancelled else { return }
        progress.done = true
        await report(progress)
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
