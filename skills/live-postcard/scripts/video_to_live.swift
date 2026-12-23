import AppKit
import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

func makeError(_ code: Int, _ msg: String) -> NSError {
    NSError(domain: "VideoToLive", code: code, userInfo: [NSLocalizedDescriptionKey: msg])
}

func writeCoverJPEG(cgImage: CGImage, outputURL: URL, contentIdentifier: String) throws {
    if FileManager.default.fileExists(atPath: outputURL.path) {
        try FileManager.default.removeItem(at: outputURL)
    }
    guard let dest = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
        throw makeError(11, "Failed to create CGImageDestination")
    }
    let metadata: [CFString: Any] = [
        kCGImageDestinationLossyCompressionQuality: 0.98,
        kCGImagePropertyMakerAppleDictionary: ["17": contentIdentifier]
    ]
    CGImageDestinationAddImage(dest, cgImage, metadata as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        throw makeError(12, "Failed to finalize cover JPEG")
    }
}

func validateLivePhoto(imageURL: URL, videoURL: URL) -> Bool {
    var done = false
    var valid = false
    PHLivePhoto.request(
        withResourceFileURLs: [imageURL, videoURL],
        placeholderImage: nil,
        targetSize: .zero,
        contentMode: .default
    ) { livePhoto, info in
        let isDegraded = (info[PHLivePhotoInfoIsDegradedKey] as? Bool) ?? false
        if isDegraded { return }
        if livePhoto != nil && info[PHLivePhotoInfoErrorKey] == nil {
            valid = true
        }
        done = true
    }
    let deadline = Date(timeIntervalSinceNow: 12)
    while !done && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.03))
    }
    return valid
}

let args = CommandLine.arguments
guard args.count >= 4 else {
    fputs("Usage: video_to_live <input_video> <output_dir> <base_name> [max_seconds<=4.8] [cover_seconds]\n", stderr)
    exit(1)
}

let inputURL = URL(fileURLWithPath: args[1])
let outputDir = URL(fileURLWithPath: args[2], isDirectory: true)
let baseName = args[3]
let maxSeconds = min(4.8, max(0.5, args.count >= 5 ? (Double(args[4]) ?? 4.6) : 4.6))
let coverSeconds = max(0.0, args.count >= 6 ? (Double(args[5]) ?? 0.0) : 0.0)

do {
    try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
    let asset = AVURLAsset(url: inputURL)
    guard let srcVideoTrack = asset.tracks(withMediaType: .video).first else {
        throw makeError(1, "Input file has no video track")
    }

    let totalSec = min(CMTimeGetSeconds(asset.duration), maxSeconds)
    let trimRange = CMTimeRange(start: .zero, duration: CMTime(seconds: totalSec, preferredTimescale: 600))
    let clampedCover = min(coverSeconds, max(0.0, totalSec - 0.05))

    let gen = AVAssetImageGenerator(asset: asset)
    gen.appliesPreferredTrackTransform = true
    gen.requestedTimeToleranceBefore = .zero
    gen.requestedTimeToleranceAfter = .zero
    let coverCG = try gen.copyCGImage(at: CMTime(seconds: clampedCover, preferredTimescale: 600), actualTime: nil)

    let width = (coverCG.width / 2) * 2
    let height = (coverCG.height / 2) * 2
    let contentId = UUID().uuidString
    let jpgURL = outputDir.appendingPathComponent("\(baseName).jpg")
    let movURL = outputDir.appendingPathComponent("\(baseName).mov")

    try writeCoverJPEG(cgImage: coverCG, outputURL: jpgURL, contentIdentifier: contentId)

    if FileManager.default.fileExists(atPath: movURL.path) {
        try FileManager.default.removeItem(at: movURL)
    }

    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = trimRange

    let comp = AVMutableVideoComposition()
    comp.renderSize = CGSize(width: width, height: height)
    comp.frameDuration = CMTime(value: 1, timescale: 30)
    let instr = AVMutableVideoCompositionInstruction()
    instr.timeRange = trimRange
    let layerInstr = AVMutableVideoCompositionLayerInstruction(assetTrack: srcVideoTrack)
    let t = srcVideoTrack.preferredTransform
    let transformedRect = CGRect(origin: .zero, size: srcVideoTrack.naturalSize).applying(t)
    let sx = CGFloat(width) / abs(transformedRect.width)
    let sy = CGFloat(height) / abs(transformedRect.height)
    let fix = t.concatenating(CGAffineTransform(translationX: -transformedRect.origin.x, y: -transformedRect.origin.y))
        .concatenating(CGAffineTransform(scaleX: sx, y: sy))
    layerInstr.setTransform(fix, at: .zero)
    instr.layerInstructions = [layerInstr]
    comp.instructions = [instr]

    let readerOut = AVAssetReaderVideoCompositionOutput(
        videoTracks: [srcVideoTrack],
        videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
    )
    readerOut.videoComposition = comp
    reader.add(readerOut)

    let writer = try AVAssetWriter(outputURL: movURL, fileType: .mov)
    let idItem = AVMutableMetadataItem()
    idItem.key = "com.apple.quicktime.content.identifier" as NSString
    idItem.keySpace = .quickTimeMetadata
    idItem.value = contentId as NSString
    idItem.dataType = kCMMetadataBaseDataType_UTF8 as String
    writer.metadata = [idItem]

    let bitrate = max(20_000_000, width * height * 10)
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
        ]
    ])
    videoInput.expectsMediaDataInRealTime = false
    writer.add(videoInput)

    let keyStill = "com.apple.quicktime.still-image-time"
    let spec: NSDictionary = [
        kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as NSString: "mdta/\(keyStill)",
        kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as NSString: kCMMetadataBaseDataType_SInt8
    ]
    var metaDesc: CMFormatDescription?
    CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
        allocator: kCFAllocatorDefault,
        metadataType: kCMMetadataFormatType_Boxed,
        metadataSpecifications: [spec] as CFArray,
        formatDescriptionOut: &metaDesc
    )
    let metaInput = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: metaDesc)
    let metaAdaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: metaInput)
    writer.add(metaInput)

    guard reader.startReading(), writer.startWriting() else {
        throw makeError(20, "Failed to start AVAssetReader/Writer")
    }
    writer.startSession(atSourceTime: .zero)

    let stillItem = AVMutableMetadataItem()
    stillItem.key = keyStill as NSString
    stillItem.keySpace = .quickTimeMetadata
    stillItem.value = Int8(0) as NSNumber
    stillItem.dataType = kCMMetadataBaseDataType_SInt8 as String
    let stillRange = CMTimeRange(
        start: CMTime(seconds: clampedCover, preferredTimescale: 600),
        duration: CMTime(value: 20, timescale: 600)
    )
    _ = metaAdaptor.append(AVTimedMetadataGroup(items: [stillItem], timeRange: stillRange))
    metaInput.markAsFinished()

    while let sample = readerOut.copyNextSampleBuffer() {
        while !videoInput.isReadyForMoreMediaData {
            Thread.sleep(forTimeInterval: 0.003)
        }
        if !videoInput.append(sample) {
            throw writer.error ?? makeError(21, "Failed appending sample buffer")
        }
    }
    videoInput.markAsFinished()

    let sema = DispatchSemaphore(value: 0)
    writer.finishWriting { sema.signal() }
    sema.wait()

    guard validateLivePhoto(imageURL: jpgURL, videoURL: movURL) else {
        throw makeError(40, "PHLivePhoto validation failed")
    }

    let res: [String: Any] = [
        "ok": true,
        "contentId": contentId,
        "jpgPath": jpgURL.path,
        "movPath": movURL.path,
        "width": width,
        "height": height,
        "duration": totalSec
    ]
    let data = try JSONSerialization.data(withJSONObject: res, options: [])
    print(String(data: data, encoding: .utf8)!)
} catch {
    fputs("ERROR: \(error.localizedDescription)\n", stderr)
    exit(1)
}
