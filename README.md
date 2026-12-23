# Live Postcard Skill · 动态实况明信片与火漆信封

把一组照片生成 **2K 高清动态明信片** 或 **3D 火漆信封拆封动图**，严格遵循 Apple Live Photo 元数据规范（`< 4.9s`），在 macOS 上通过原生 `PhotoKit` 一键静默导入系统「照片（Photos.app）」生成可按压播放的 **实况照片（Live Photo）**。

- **在线体验工坊（Vercel）**：https://live-postcard-one.vercel.app

---

## 核心能力

| 模块 | 说明 |
| --- | --- |
| **8 种动态明信片风格** | `春风草野`（拍立得揭膜对角展开）、`冬日落雪`（4:3 横版日照金山落雪飘落）、`木板拍立得`（4:3 软木板 5 图依次显影）、`仰望秋叶`、`仰望红叶`、`波光粼粼`、`夕阳雪山`、`雨夜幸福树` |
| **独立火漆信封 Tab** | 3D 霍格沃茨复古羊皮纸信封 + 火漆印拆封 + 卡片滑出并实时生长动态画面，支持翻面查看邮票与手写寄语 |
| **每个风格统一 4 项操作** | `1. 批量换图` · `2. 重新打开改文字` · `3. 导入 Mac 相册` · `4. 将信封版本导入 Mac 相册` |
| **原生 macOS Live Photo 工具链** | 内置 Swift `AVAssetWriter` + `CGImageDestination` + `PHLivePhoto` 校验器与签名版 `LivePhotoImporter.app`（`PhotoKit` 写入），支持帧序列或任意 `.mp4/.mov` 视频一键转实况并进 Mac 相册 |
| **云端与本地双通道导出** | 本地开启 `bridge_server.py` 时，线上 Vercel 页面也可跨源直连 `127.0.0.1:5173` 一键静默写入 Mac 相册；未开启本地桥接时自动降级为纯浏览器 `WebCodecs` 合成 `.JPG + .MOV` 实况压缩包 |

---

## 快速安装 Skill

### 方式一：通过 `npx skills` 一键安装（推荐，支持 Antigravity / Claude Code / Codex / Cursor）

```bash
npx skills add JoyceJin0913/live-postcard-skill
```

### 方式二：手动克隆安装

```bash
git clone https://github.com/JoyceJin0913/live-postcard-skill.git
mkdir -p ~/.agents/skills ~/.codex/skills
cp -Rn live-postcard-skill/skills/live-postcard ~/.agents/skills/live-postcard
cp -Rn live-postcard-skill/skills/live-postcard ~/.codex/skills/live-postcard
```

---

## 在 macOS 上开启「一键导入 Mac 相册」本地桥接

如果你希望在线工坊（https://live-postcard-one.vercel.app）或 Agent 生成的明信片直接静默导入 Mac「照片」App，只需编译并启动本地 PhotoKit 桥接服务（仅需 macOS 自带 Xcode Command Line Tools，零第三方依赖）：

```bash
cd ~/.agents/skills/live-postcard
bash scripts/build_mac_tools.sh
python3 scripts/bridge_server.py 127.0.0.1 5173
```

启动后刷新 https://live-postcard-one.vercel.app ，右上角会亮起绿点 **「Mac 相册直连已就绪」**，点击底部 **「导入 Mac 相册」** 或 **「将信封版本导入 Mac 相册」** 即可一键写入系统相册。

---

## 常见触发指令示例

安装 Skill 后，你可以直接用自然语言对 Agent 说：

- `帮我把这个视频前 4.6 秒转成一张 Live Photo 并导入我的 Mac 相册`
- `帮我启动 Live 明信片的本地 Mac 相册桥接服务，让我能从网页一键导入实况图`
- `用春风草野 / 冬日落雪 / 木板拍立得风格把这几张照片做成带火漆信封拆封的 Live 明信片导入 Mac`
- `帮我新增一种动态明信片风格，控制在 4.9 秒以内导出 2K 实况照片`

---

## 仓库目录结构

```text
live-postcard-skill/
├── README.md
├── LICENSE
└── skills/
    └── live-postcard/
        ├── SKILL.md                           # Agent 核心工作流指令
        ├── scripts/
        │   ├── build_mac_tools.sh             # 一键编译 Swift 编码器与 PhotoKit 导入助手 .app
        │   ├── frames_to_live.swift           # 2K 帧序列 -> Apple 配对 .JPG + .MOV + PHLivePhoto 校验
        │   ├── video_to_live.swift            # 任意 .mp4/.mov 视频截前 <=4.8s -> Apple Live Photo
        │   ├── photo_importer.swift           # 原生 PhotoKit 实况照片静默导入器
        │   └── bridge_server.py               # 支持 CORS / Private Network 的本地 5173 相册直连桥
        └── references/
            ├── apple-live-photo-spec.md       # Apple Live Photo 配对底层元数据规范与避坑指南
            └── postcard-styles.md             # 8 大动态明信片风格与 3D 火漆信封双 Tab 架构规范
```

## License

MIT
