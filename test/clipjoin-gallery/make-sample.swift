import AppKit
import AVFoundation
import CoreVideo

guard CommandLine.arguments.count == 3 else { fatalError("usage: make-sample image.jpg clip.mp4") }
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let source = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(input as CFURL, nil)!, 0, nil)!
let width = 720, height = 1280, fps: Int32 = 30, frames = 120
if FileManager.default.fileExists(atPath: output.path) { try FileManager.default.removeItem(at: output) }
let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
])
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: width,
    kCVPixelBufferHeightKey as String: height
])
writer.add(video)
precondition(writer.startWriting())
writer.startSession(atSourceTime: .zero)
let color = CGColorSpace(name: CGColorSpace.sRGB)!
for n in 0..<frames {
    while !video.isReadyForMoreMediaData {
        if writer.status == .failed { fatalError(String(describing: writer.error)) }
        Thread.sleep(forTimeInterval: 0.003)
    }
    var buffer: CVPixelBuffer?
    precondition(CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, adaptor.pixelBufferPool!, &buffer) == kCVReturnSuccess)
    let pixel = buffer!
    CVPixelBufferLockBaseAddress(pixel, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: width, height: height,
                        bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: color,
                        bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)!
    let slide = Double(n) / Double(frames - 1)
    let zoom = 1.025 + slide * 0.065
    let scale = max(Double(width) / Double(source.width), Double(height) / Double(source.height)) * zoom
    let w = Double(source.width) * scale, h = Double(source.height) * scale
    ctx.interpolationQuality = .high
    ctx.draw(source, in: CGRect(x: (Double(width) - w) / 2 + slide * 7,
                                y: (Double(height) - h) / 2, width: w, height: h))
    CVPixelBufferUnlockBaseAddress(pixel, [])
    precondition(adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(n), timescale: fps)))
}
video.markAsFinished()
let finished = DispatchSemaphore(value: 0)
writer.finishWriting { finished.signal() }
finished.wait()
precondition(writer.status == .completed, String(describing: writer.error))
