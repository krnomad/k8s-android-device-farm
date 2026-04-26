import AppKit
import AVFoundation
import Foundation

let args = CommandLine.arguments
guard args.count == 3 else {
    fputs("usage: render_text_mp4.swift <input-log> <output-mp4>\n", stderr)
    exit(2)
}

let inputPath = args[1]
let outputPath = args[2]
let logText = (try? String(contentsOfFile: inputPath, encoding: .utf8)) ?? "(unable to read log)"

let outputURL = URL(fileURLWithPath: outputPath)
try? FileManager.default.removeItem(at: outputURL)

let width = 1280
let height = 720
let fps: Int32 = 2
let seconds: Int64 = 8
let frameCount = Int(fps) * Int(seconds)

let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
let outputSettings: [String: Any] = [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: width,
    AVVideoHeightKey: height,
]

let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: outputSettings)
writerInput.expectsMediaDataInRealTime = false

let bufferAttributes: [String: Any] = [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
    kCVPixelBufferWidthKey as String: width,
    kCVPixelBufferHeightKey as String: height,
]

let adaptor = AVAssetWriterInputPixelBufferAdaptor(
    assetWriterInput: writerInput,
    sourcePixelBufferAttributes: bufferAttributes
)

guard writer.canAdd(writerInput) else {
    fputs("cannot add AVAssetWriter input\n", stderr)
    exit(1)
}
writer.add(writerInput)

func makeFrame() -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(
        kCFAllocatorDefault,
        width,
        height,
        kCVPixelFormatType_32ARGB,
        bufferAttributes as CFDictionary,
        &buffer
    )
    guard let pixelBuffer = buffer else {
        fatalError("failed to allocate pixel buffer")
    }

    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let context = CGContext(
        data: CVPixelBufferGetBaseAddress(pixelBuffer),
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
    )!

    context.setFillColor(NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.09, alpha: 1).cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)

    let titleStyle = NSMutableParagraphStyle()
    titleStyle.lineBreakMode = .byTruncatingTail

    let bodyStyle = NSMutableParagraphStyle()
    bodyStyle.lineBreakMode = .byWordWrapping
    bodyStyle.lineSpacing = 5

    let titleAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: 28, weight: .semibold),
        .foregroundColor: NSColor(calibratedRed: 0.86, green: 0.94, blue: 1.0, alpha: 1),
        .paragraphStyle: titleStyle,
    ]

    let bodyAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: 20, weight: .regular),
        .foregroundColor: NSColor(calibratedRed: 0.92, green: 0.94, blue: 0.90, alpha: 1),
        .paragraphStyle: bodyStyle,
    ]

    let footerAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: 16, weight: .regular),
        .foregroundColor: NSColor(calibratedRed: 0.62, green: 0.70, blue: 0.76, alpha: 1),
    ]

    NSString(string: "Device Farm M2 QA Evidence").draw(
        in: NSRect(x: 48, y: 36, width: width - 96, height: 44),
        withAttributes: titleAttributes
    )

    let visibleLog = logText
        .split(separator: "\n", omittingEmptySubsequences: false)
        .suffix(20)
        .joined(separator: "\n")

    NSString(string: visibleLog).draw(
        in: NSRect(x: 56, y: 112, width: width - 112, height: height - 190),
        withAttributes: bodyAttributes
    )

    NSString(string: outputURL.lastPathComponent).draw(
        in: NSRect(x: 56, y: height - 54, width: width - 112, height: 28),
        withAttributes: footerAttributes
    )

    NSGraphicsContext.restoreGraphicsState()
    return pixelBuffer
}

guard writer.startWriting() else {
    fputs("failed to start writer: \(String(describing: writer.error))\n", stderr)
    exit(1)
}
writer.startSession(atSourceTime: .zero)

let frame = makeFrame()
for index in 0..<frameCount {
    while !writerInput.isReadyForMoreMediaData {
        Thread.sleep(forTimeInterval: 0.01)
    }
    let time = CMTime(value: CMTimeValue(index), timescale: fps)
    adaptor.append(frame, withPresentationTime: time)
}

writerInput.markAsFinished()
let sema = DispatchSemaphore(value: 0)
writer.finishWriting {
    sema.signal()
}
sema.wait()

if writer.status != .completed {
    fputs("writer failed: \(String(describing: writer.error))\n", stderr)
    exit(1)
}

print(outputPath)
