// Makes a film of twelve seconds from one photo, for windows.py on a Mac without ffmpeg.
//   swift film.swift photo.jpg film.mov
import AVFoundation
import CoreImage
import Foundation

let still = URL(fileURLWithPath: CommandLine.arguments[1])
let film = URL(fileURLWithPath: CommandLine.arguments[2])
let (width, height, rate, frames) = (960.0, 640.0, 15, 180)

func words(_ key: String, _ value: String) -> AVMetadataItem {
    let item = AVMutableMetadataItem()
    item.keySpace = .quickTimeMetadata
    item.key = key as NSString
    item.value = value as NSString
    item.dataType = kCMMetadataBaseDataType_UTF8 as String
    return item
}

guard let photo = CIImage(contentsOf: still, options: [.applyOrientationProperty: true]) else { fatalError("no photo") }
let writer = try AVAssetWriter(outputURL: film, fileType: .mov)
writer.metadata = [words("com.apple.quicktime.creationdate", "2026-12-20T09:30:00-0800"),
                   words("com.apple.quicktime.model", "iPhone 17 Pro")]
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 1_500_000]])
let buffers = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
writer.add(input)
guard writer.startWriting() else { fatalError("\(String(describing: writer.error))") }
writer.startSession(atSourceTime: .zero)
let context = CIContext()
let fill = max(width / photo.extent.width, height / photo.extent.height)
for frame in 0..<frames {
    while !input.isReadyForMoreMediaData { usleep(2000) }
    let scale = fill * (1 + Double(frame) / 1800)
    let picture = photo
        .transformed(by: CGAffineTransform(translationX: -photo.extent.midX, y: -photo.extent.midY))
        .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        .transformed(by: CGAffineTransform(translationX: width / 2, y: height / 2))
    var buffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, buffers.pixelBufferPool!, &buffer)
    context.render(picture, to: buffer!, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    guard buffers.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(rate)))
    else { fatalError("\(String(describing: writer.error))") }
}
input.markAsFinished()
writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(rate)))
await writer.finishWriting()
guard writer.status == .completed else { fatalError("\(String(describing: writer.error))") }
