---
name: live-postcard
description: 生成 2K 动态实况明信片（8 种风格 + 3D 火漆信封拆封），或将任意视频/序列帧打包为严格符合 Apple 规范的 <4.9s Live Photo (.JPG + .MOV) 并通过原生 PhotoKit 一键导入 macOS「照片（Photos.app）」。当用户提到 Live Photo、实况照片、实况图、动态明信片、火漆信封明信片、导入 Mac 相册、视频转 Live 图，或调用 live-postcard 时使用。
---

# Live Postcard（动态实况明信片 & macOS Live Photo 工具链）

本 Skill 提供两条完整链路：

1. **交互式双 Tab 动态明信片工坊**（在线版：`https://live-postcard-one.vercel.app` + 本地 `127.0.0.1:5173` PhotoKit 相册直连桥）：
   - **Tab 1（选择风格与传图）**：内置 8 种独立风格（`春风草野`、`冬日落雪`、`木板拍立得`、`仰望秋叶`、`仰望红叶`、`波光粼粼`、`夕阳雪山`、`雨夜幸福树`），支持单张点选换图或拖拽批量换图。
   - **Tab 2（火漆信封 × 动态图）**：独立 3D 霍格沃茨复古火漆信封舞台，自动同步 Tab 1 当前选中的风格、已上传的照片与修改后的寄语文字。
   - **每个风格下统一固定 4 项核心操作**：
     1. `批量换图`
     2. `重新打开改文字`（修改封面文案与背面寄语并重播动效）
     3. `导入 Mac 相册`（导出 `< 4.9s` 2K 纯动态明信片 Live Photo）
     4. `将信封版本导入 Mac 相册`（导出 `< 4.9s` 2K「未拆封火漆信封封面 → 拆封滑出动态明信片」Live Photo）

2. **原生 macOS Swift Live Photo 编码与 PhotoKit 静默导入命令行**：
   - 将任意 `.mp4` / `.mov` 视频（自动截取 `< 4.9s`）或 2K 帧序列文件夹，打包为通过 `PHLivePhoto.request` 官方校验的 `.jpg` + `.mov` 实况照片对，并通过带独立 `CFBundleIdentifier` 签名的 `LivePhotoImporter.app` 静默导入 macOS `Photos.app`。

---

## 快速工作流

### 场景 A：初始化 / 编译 macOS 原生工具（首次运行必做）

所有二进制均使用 macOS 原生 `swiftc`（`AVFoundation` + `ImageIO` + `Photos` 框架）现场编译，零第三方依赖：

```bash
SKILL_DIR="$(cd "$(dirname "$0")" && pwd)" # 或定位到本 SKILL.md 所在目录
bash "$SKILL_DIR/scripts/build_mac_tools.sh"
```

编译产物位于 `$SKILL_DIR/bin/`：
- `bin/frames_to_live`：帧序列转 Live Photo 编码器 + `PHLivePhoto` 验证器
- `bin/video_to_live`：任意 `.mp4`/`.mov` 视频截取前 `<= 4.8s` 转 Live Photo 编码器
- `bin/LivePhotoImporter.app`：带 `NSPhotoLibraryAddUsageDescription` 与 ad-hoc 签名的 `PhotoKit` 相册导入助手

---

### 场景 B：把用户的视频（`.mp4` / `.mov`）转成 Live Photo 并导入 Mac 相册

1. 确保已执行 `scripts/build_mac_tools.sh`。
2. 调用 `bin/video_to_live` 生成配对的 `.jpg` 与 `.mov`（时长必须 `<= 4.8s`，推荐 `4.6s`）：
   ```bash
   "$SKILL_DIR/bin/video_to_live" "/path/to/input.mp4" "/tmp/live_out" "IMG_LIVE_0001" 4.6 0.0
   ```
   参数依次为：`<input_video>` `<output_dir>` `<base_name>` `[max_seconds<=4.8]` `[cover_time_sec]`。
3. 调用 `bridge_server.py --import-pair` 通过 `PhotoKit` 一键导入系统「照片」：
   ```bash
   python3 "$SKILL_DIR/scripts/bridge_server.py" --import-pair "/tmp/live_out/IMG_LIVE_0001.jpg" "/tmp/live_out/IMG_LIVE_0001.mov"
   ```

> **注意**：首次写入相册时，macOS TCC 会弹出「LivePhotoImporter 想要添加到您的照片」系统授权框，提醒用户点击「允许」即可。绝不要使用 AppleScript `tell application "Photos" to import`，它在现代 macOS 上会报 `-1728` 或拆散为两张独立媒体。

---

### 场景 C：把帧序列（Canvas 离线渲染或图片目录）合成 2K Live Photo 并导入 Mac 相册

```bash
"$SKILL_DIR/bin/frames_to_live" "/path/to/frames_dir" "/tmp/live_out" "IMG_POSTCARD_01" 30 last
python3 "$SKILL_DIR/scripts/bridge_server.py" --import-pair "/tmp/live_out/IMG_POSTCARD_01.jpg" "/tmp/live_out/IMG_POSTCARD_01.mov"
```

- **封面帧策略（`cover_arg`）**：
  - 纯动态明信片传 `last`（取末尾定格帧作为相册缩略图封面，长按时从头播放生长/飘落/展开动画）。
  - 火漆信封拆封版传 `0`（取第 0 帧「未拆封的火漆信封」作为悬念封面，长按时拆开火漆滑出动态明信片）。
- **总帧数约束**：`frameCount / fps` 必须严格 **`< 4.9s`**（推荐 `30fps × 138 帧 = 4.60s`），否则 macOS / iOS 相册可能拒绝激活实况按压播放。

---

### 场景 D：配合在线 Web 工坊开启本地一键导入桥接

当用户在浏览器使用 `https://live-postcard-one.vercel.app` 或本地自定义明信片网页，希望点击按钮直接导入 Mac 相册时，在后台启动桥接服务：

```bash
bash "$SKILL_DIR/scripts/build_mac_tools.sh"
python3 "$SKILL_DIR/scripts/bridge_server.py" 127.0.0.1 5173
```

`bridge_server.py` 已内置 `Access-Control-Allow-Origin: *` 与 `Access-Control-Allow-Private-Network: true`，支持 HTTPS 线上页面安全直连本地 `127.0.0.1:5173/api/export-live`。

---

## 进阶参考文档

- **Apple Live Photo 底层配对规范与编码避坑**：需要排查实况配对失败、画质模糊或自定义新编码器时，读取 `references/apple-live-photo-spec.md`。
- **8 大动态明信片风格与双 Tab 视觉工程规范**：需要复刻、修改或新增动态明信片风格（如等比 cover 裁剪、2K 渐进半采样抗锯齿、`4.6s` 时间轴分配）时，读取 `references/postcard-styles.md`。
