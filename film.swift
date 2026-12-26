import AVFoundation
import AppKit
let folder = CommandLine.arguments[1], name = CommandLine.arguments[2], W = 1280, H = 832
let writer = try! AVAssetWriter(outputURL: URL(fileURLWithPath: folder + "/" + name + ".mp4"), fileType: .mp4)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000]])
let feed = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
var k = 0
while let img = NSImage(contentsOfFile: folder + "/" + name + String(format: "-%03d.jpg", k))?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
  autoreleasepool {
    var b: CVPixelBuffer?; CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_32BGRA, nil, &b); let f = b!
    CVPixelBufferLockBaseAddress(f, [])
    let c = CGContext(data: CVPixelBufferGetBaseAddress(f), width: W, height: H, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(f), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    c.interpolationQuality = .high; c.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H)); CVPixelBufferUnlockBaseAddress(f, [])
    while !input.isReadyForMoreMediaData { usleep(3000) }
    feed.append(f, withPresentationTime: CMTime(value: Int64(k), timescale: 30)); k += 1
  }
}
input.markAsFinished(); let s = DispatchSemaphore(value: 0); writer.finishWriting { s.signal() }; s.wait(); print("FILM", name, k, writer.status.rawValue)
