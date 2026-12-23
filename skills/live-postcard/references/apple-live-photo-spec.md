# Apple Live Photo 配对规范与 macOS 导入避坑指南

要让一张静态 `.JPG` 与一段 `.MOV` 视频被 macOS `Photos.app` 和 iOS 相册识别为同一张可按压播放的 **Live Photo（实况照片）**，必须同时满足以下三项底层元数据契约与时长限制：

## 1. 同一 UUID（`contentIdentifier`）双向绑定

生成一个新的大写 `UUID`（如 `E621E1F8-C36C-495A-93FC-0C247A3E6E5F`）：

1. **静态封面 JPEG**：
   - 在 `ImageIO` 的 `kCGImagePropertyMakerAppleDictionary` 字典中写入键 `"17"`（即十六进制 tag `0x0011`），值为该 `UUID` 字符串。
   - 纯前端 WebCodecs 降级导出时，需在 JPEG `APP1 (Exif)` 段注入 `Make = "Apple"` 以及 `Apple iOS\0` 格式的 `MakerNote` tag `0x0011`（ASCII 字符串）。
2. **动态视频 `.MOV`**：
   - 顶层 QuickTime 元数据（`AVMetadataKeySpace.quickTimeMetadata` / `mdta`）必须包含键 `com.apple.quicktime.content.identifier`，值为同一个 `UUID`。

## 2. 时序元数据轨道（`still-image-time`）

`.MOV` 容器内除了 H.264/HEVC 视频轨外，**必须包含一条独立的 `metadata` 轨（`kCMMetadataFormatType_Boxed`）**：
- Identifier：`mdta/com.apple.quicktime.still-image-time`
- DataType：`kCMMetadataBaseDataType_SInt8`（单字节 `0`）
- `timeRange`：指向封面图在视频中所对应的精确帧时间戳（例如纯明信片取末尾定格帧 `stillIndex / fps`，火漆信封拆封版取第 `0` 帧 `0.0s`）。缺少该轨道会导致 `PHLivePhoto.request` 校验直接失败，导入相册后退化为「一张普通照片 + 一段独立视频」。

## 3. 黄金时长与高码率画质规则

- **时长上限 `< 4.9s`**：实况照片在 Apple 生态的标准窗口是 `1.5s ~ 4.8s`。超过 `4.9s` 的 `.MOV` 即使配对元数据正确，在部分 macOS / iOS 版本中也会无法触发长按实况播放。工程上统一采用 **`30fps × 138 帧 = 4.60s`**（兼顾充裕的叙事展开与 100% 实况兼容性）。
- **H.264 码率**：动态雨丝、雪花、波光、木纹和羊皮纸纹理含有大量高频细节，码率过低会严重吞噬小尺寸人像照片的五官清晰度。2K 分辨率（`1620×2160` 或 `2160×1620`）应使用 **`24 ~ 35 Mbps`**（`High@AutoLevel`，Rec.709 色彩空间）。

## 4. 为什么必须用 `PhotoKit` `.app` 而不是 AppleScript？

- 在 macOS Sonoma / Sequoia 及更高版本中，`osascript -e 'tell application "Photos" to import ...'` 经常抛出 `-1728` 权限错误，或者把 `.jpg` 和 `.mov` 当成两个互不关联的文件分别导入。
- 裸命令行二进制直接调用 `PHPhotoLibrary.requestAuthorization(for: .addOnly)` 会因为缺少独立 `Info.plist` 中的 `NSPhotoLibraryAddUsageDescription` 而被 TCC 直接拒绝或崩溃。
- **标准解法**：使用 `scripts/build_mac_tools.sh` 编译出带 `Info.plist` 与 ad-hoc `codesign` 的最小无界面辅助包 `LivePhotoImporter.app`（`LSUIElement = true`），通过 `/usr/bin/open -W -n -a LivePhotoImporter.app --args <jpg> <mov> <result.json>` 调用 `PHAssetCreationRequest.forAsset()`，显式把 `.jpg` 注册为 `.photo`、把 `.mov` 注册为 `.pairedVideo`，实现 100% 稳定、静默的原生实况入库。
