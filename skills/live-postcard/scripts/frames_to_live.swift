import AppKit
import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

func makeError(_ code: Int, _ msg: String) -> NSError {
    NSError(domain: "FramesToLive", code: code, userInfo: [NSLocalizedDescriptionKey: msg])
}

func loadCGImage(at url: URL) throws -> CGImage {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        throw makeError(10, "Failed to decode image: \(url.path)")
    }
    return img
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
        kCGImagePropertyMakerAppleDictionary: [
            "17": contentIdentifier
        ]
    ]
    CGImageDestinationAddImage(dest, cgImage, metadata as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        throw makeError(12, "Failed to finalize cover JPEG")
    }
}

func fillPixelBuffer(_ pixelBuffer: CVPixelBuffer, with cgImage: CGImage, width: Int, height: Int, colorSpace: CGColorSpace) throws {
    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

    guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
        throw makeError(20, "CVPixelBuffer baseAddress is nil")
    }
    let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard let ctx = CGContext(
        data: baseAddress,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        throw makeError(21, "Failed to create CGContext for CVPixelBuffer")
    }
    ctx.interpolationQuality = .high
    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
}

func encodeLiveMOV(frameURLs: [URL], outputURL: URL, width: Int, height: Int, fps: Int32, stillIndex: Int, contentIdentifier: String) throws {
    if FileManager.default.fileExists(atPath: outputURL.path) {
        try FileManager.default.removeItem(at: outputURL)
    }

    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)

    let idItem = AVMutableMetadataItem()
    idItem.key = "com.apple.quicktime.content.identifier" as NSString
    idItem.keySpace = .quickTimeMetadata
    idItem.value = contentIdentifier as NSString
    idItem.dataType = kCMMetadataBaseDataType_UTF8 as String
    writer.metadata = [idItem]

    let bitrate = max(24_000_000, width * height * 10)
    let videoSettings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoColorPropertiesKey: [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
        ],
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            AVVideoExpectedSourceFrameRateKey: Int(fps),
            AVVideoMaxKeyFrameIntervalKey: Int(fps / 2),
            AVVideoAllowFrameReorderingKey: true
        ]
    ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    videoInput.expectsMediaDataInRealTime = false

    let sourceBufferAttrs: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferCGImageCompatibilityKey as String: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: videoInput,
        sourcePixelBufferAttributes: sourceBufferAttrs
    )
    guard writer.canAdd(videoInput) else {
        throw makeError(22, "Cannot add video input to AVAssetWriter")
    }
    writer.add(videoInput)

    let keyStillImageTime = "com.apple.quicktime.still-image-time"
    let spec: NSDictionary = [
        kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as NSString: "mdta/\(keyStillImageTime)",
        kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as NSString: kCMMetadataBaseDataType_SInt8
    ]
    var metaFormatDesc: CMFormatDescription?
    let status = CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
        allocator: kCFAllocatorDefault,
        metadataType: kCMMetadataFormatType_Boxed,
        metadataSpecifications: [spec] as CFArray,
        formatDescriptionOut: &metaFormatDesc
    )
    guard status == noErr, let formatDesc = metaFormatDesc else {
        throw makeError(23, "Failed to create metadata format description (\(status))")
    }
    let metaInput = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: formatDesc)
    metaInput.expectsMediaDataInRealTime = false
    let metaAdaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: metaInput)
    guard writer.canAdd(metaInput) else {
        throw makeError(24, "Cannot add metadata input to AVAssetWriter")
    }
    writer.add(metaInput)

    guard writer.startWriting() else {
        throw writer.error ?? makeError(25, "writer.startWriting failed")
    }
    writer.startSession(atSourceTime: .zero)

    while !metaInput.isReadyForMoreMediaData {
        Thread.sleep(forTimeInterval: 0.005)
    }
    let stillItem = AVMutableMetadataItem()
    stillItem.key = keyStillImageTime as NSString
    stillItem.keySpace = .quickTimeMetadata
    stillItem.value = Int8(0) as NSNumber
    stillItem.dataType = kCMMetadataBaseDataType_SInt8 as String
    let stillStart = CMTime(value: Int64(stillIndex), timescale: fps)
    let stillRange = CMTimeRange(start: stillStart, duration: CMTime(value: 1, timescale: fps))
    let metaGroup = AVTimedMetadataGroup(items: [stillItem], timeRange: stillRange)
    guard metaAdaptor.append(metaGroup) else {
        throw writer.error ?? makeError(26, "Failed to append still-image-time metadata")
    }
    metaInput.markAsFinished()

    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    for (index, url) in frameURLs.enumerated() {
        autoreleasepool {
            while !videoInput.isReadyForMoreMediaData {
                Thread.sleep(forTimeInterval: 0.003)
            }
        }
        guard let pool = adaptor.pixelBufferPool else {
            throw makeError(27, "PixelBufferPool is nil")
        }
        var pbOut: CVPixelBuffer?
        let cvErr = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pbOut)
        guard cvErr == kCVReturnSuccess, let pixelBuffer = pbOut else {
            throw makeError(28, "Failed to allocate CVPixelBuffer (\(cvErr))")
        }
        let cgImg = try loadCGImage(at: url)
        try fillPixelBuffer(pixelBuffer, with: cgImg, width: width, height: height, colorSpace: colorSpace)

        let pts = CMTime(value: Int64(index), timescale: fps)
        if !adaptor.append(pixelBuffer, withPresentationTime: pts) {
            throw writer.error ?? makeError(29, "Failed appending frame \(index)")
        }
    }

    videoInput.markAsFinished()

    let sema = DispatchSemaphore(value: 0)
    writer.finishWriting { sema.signal() }
    sema.wait()

    if writer.status != .completed {
        throw writer.error ?? makeError(30, "AVAssetWriter failed with status \(writer.status.rawValue)")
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
        } else if let err = info[PHLivePhotoInfoErrorKey] as? Error {
            fputs("PHLivePhoto validation error: \(err.localizedDescription)\n", stderr)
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
    fputs("Usage: frames_to_live <frames_dir> <output_dir> <base_name> [fps] [cover_index|last]\n", stderr)
    exit(1)
}

let framesDir = URL(fileURLWithPath: args[1], isDirectory: true)
let outputDir = URL(fileURLWithPath: args[2], isDirectory: true)
let baseName = args[3]
let fps = Int32(args.count >= 5 ? (Int(args[4]) ?? 30) : 30)
let coverArg = args.count >= 6 ? args[5] : "0"

do {
    let files = try FileManager.default.contentsOfDirectory(at: framesDir, includingPropertiesForKeys: nil)
        .filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

    guard !files.isEmpty else {
        throw makeError(1, "No frame images found in \(framesDir.path)")
    }

    try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

    let stillIndex: Int
    if coverArg == "last" || coverArg == "-1" {
        stillIndex = max(0, files.count - min(5, files.count))
    } else {
        stillIndex = min(max(0, Int(coverArg) ?? 0), files.count - 1)
    }

    let coverImage = try loadCGImage(at: files[stillIndex])
    let width = (coverImage.width / 2) * 2
    let height = (coverImage.height / 2) * 2

    let contentId = UUID().uuidString
    let jpgURL = outputDir.appendingPathComponent("\(baseName).jpg")
    let movURL = outputDir.appendingPathComponent("\(baseName).mov")

    try writeCoverJPEG(cgImage: coverImage, outputURL: jpgURL, contentIdentifier: contentId)
    try encodeLiveMOV(
        frameURLs: files,
        outputURL: movURL,
        width: width,
        height: height,
        fps: fps,
        stillIndex: stillIndex,
        contentIdentifier: contentId
    )

    guard validateLivePhoto(imageURL: jpgURL, videoURL: movURL) else {
        throw makeError(40, "PHLivePhoto validation failed for generated pair")
    }

    let result: [String: Any] = [
        "ok": true,
        "contentId": contentId,
        "jpgPath": jpgURL.path,
        "movPath": movURL.path,
        "frameCount": files.count,
        "fps": Int(fps),
        "width": width,
        "height": height,
        "duration": Double(files.count) / Double(fps)
    ]
    let jsonData = try JSONSerialization.data(withJSONObject: result, options: [])
    print(String(data: jsonData, encoding: .utf8)!)
} catch {
    fputs("ERROR: \(error.localizedDescription)\n", stderr)
    exit(1)
}
