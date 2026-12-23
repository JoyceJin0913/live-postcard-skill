import AppKit
import Foundation
import Photos

func writeResult(_ dict: [String: Any], to path: String) {
    if let data = try? JSONSerialization.data(withJSONObject: dict, options: []) {
        try? data.write(to: URL(fileURLWithPath: path))
    }
}

let args = CommandLine.arguments
guard args.count >= 4 else {
    fputs("Usage: LivePhotoImporter <image.jpg> <video.mov> <result.json>\n", stderr)
    exit(1)
}

let imageURL = URL(fileURLWithPath: args[1])
let videoURL = URL(fileURLWithPath: args[2])
let resultPath = args[3]

let currentStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
if currentStatus == .notDetermined {
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.activate(ignoringOtherApps: true)
}

var finished = false

PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
    guard status == .authorized || status == .limited else {
        writeResult([
            "ok": false,
            "error": "未获得「照片」写入权限（状态码 \(status.rawValue)），请在 系统设置 → 隐私与安全性 → 照片 中允许 Live 明信片导入助手。"
        ], to: resultPath)
        finished = true
        return
    }

    var createdId = ""
    PHPhotoLibrary.shared().performChanges({
        let req = PHAssetCreationRequest.forAsset()
        let photoOpts = PHAssetResourceCreationOptions()
        photoOpts.shouldMoveFile = false
        req.addResource(with: .photo, fileURL: imageURL, options: photoOpts)

        let videoOpts = PHAssetResourceCreationOptions()
        videoOpts.shouldMoveFile = false
        req.addResource(with: .pairedVideo, fileURL: videoURL, options: videoOpts)

        createdId = req.placeholderForCreatedAsset?.localIdentifier ?? ""
    }) { success, error in
        if success {
            writeResult([
                "ok": true,
                "importedCount": 1,
                "photoAssetId": createdId,
                "importedFilename": imageURL.lastPathComponent,
                "method": "PhotoKit"
            ], to: resultPath)
        } else {
            writeResult([
                "ok": false,
                "error": error?.localizedDescription ?? "PhotoKit performChanges 失败"
            ], to: resultPath)
        }
        finished = true
    }
}

let deadline = Date(timeIntervalSinceNow: 90)
while !finished && Date() < deadline {
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.04))
}

if !finished {
    writeResult(["ok": false, "error": "等待照片图库授权或写入超时"], to: resultPath)
    exit(2)
}
exit(0)
