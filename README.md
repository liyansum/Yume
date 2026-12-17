# Yume

Yume 是一个面向 iPhone 和 iPad 的开源、本地多引擎视觉小说与 RPG 兼容运行器。游戏由用户从“文件”App 导入，识别、解包、运行和存档均在设备本地完成。

## 使用

从游戏库右上角的加号选择游戏文件夹、ZIP、7z 或 RAR，可多选。建议每个压缩包只放一个游戏，保留原项目目录。遇到多个独立入口时按提示选择。点卡片进入详情，长按卡片或点最近游玩的横幅可以直接启动。

- 游戏中用手柄按钮显隐按键，滑杆菜单可调整大小、透明度及振动。RPG 方向盘支持按住、滑动换向与斜向，右侧为确认、取消、翻页及跑步。视觉小说保留回退、快进、取消和确认，绑定由具体游戏决定。
- 先使用游戏内菜单保存，再退出。详情页提供存档库绑定和 `.yumesave` 备份导入、导出。标准 RGSS 存档、Ren’Py 存档和网页本地存储使用游戏绑定的独立目录。自定义脚本写入路径、依赖桌面文件系统的插件可能不兼容。没有通用即时存档。
- 同一进程内再次启动已运行过的 Ruby 或 Python 解释器有重入限制。如提示重启，请彻底关闭 Yume 后再打开。遇到黑屏或异常退出，可从设置导出诊断。
- 在“设置 → 运行时包”查看个人版已内置的 XP、VX、VX Ace 素材。优先使用游戏自身资源，其次查找项目内或外层同包的 `RTP/`，再使用匹配版本的内置素材和手动导入包。兼容脚本随 App 安装。

## 当前引擎范围

- Ren'Py 7 / 8
- RPG Maker XP / VX / VX Ace（RGSS1–3）
- RPG Maker MV / MZ
- ONScripter / NScripter
- Kirikiri 2 / Kirikiri Z（XP3）
- TyranoScript
- Flash（Ruffle，无 JIT）
- Artemis（ASB / IET / PFS，实验性）

兼容性以实际游戏版本、资源格式和插件为准。Yume 不执行 Windows EXE、DLL、Node 原生模块或游戏附带的原生插件，也不支持 DRM、自定义加密或需要联网验证的内容。

## 项目原则

- 完全离线，无账号、无遥测、无游戏下载入口。
- 仓库与公开 CI 产物不分发商业游戏、官方 RTP、密钥、破解补丁或游戏素材。
- 所有运行时随源码固定并静态构建，不下载引擎、不使用 JIT。
- 导入内容复制到 App 容器；原始文件与存档不会被静默覆盖。
- 项目不面向 App Store / TestFlight，主要用于自建签名、研究和社区侧载。

## 构建

要求 macOS、Xcode 26、iOS 18 SDK、Swift 6、CMake 3.28+、Ninja，以及构建脚本中列出的原生工具链。

```bash
Scripts/verify_pretest.sh

xcodebuild \
  -project Yume.xcodeproj \
  -scheme Yume \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  ARCHS=arm64 \
  ONLY_ACTIVE_ARCH=YES \
  CODE_SIGNING_ALLOWED=NO \
  build
```

首次构建会准备体积较大的原生依赖。仓库也提供手动触发的 GitHub Actions 工作流，用于生成未签名 arm64 IPA。

仅供个人使用的无签名包可以在本地打包后再签名。将合法持有的素材按 `xp/Graphics`、`vx/Audio`、`vx-ace/Fonts` 等目录放在仓库外，保留各代 `Audio` 和 `Graphics` 原目录。脚本也接受每代多一层 `app/` 的布局。遵守[官方 RTP 使用协议](https://www.rpgmakerweb.com/run-time-package)，请勿将生成的含素材包上传至公开仓库或发布页。

```bash
python3 Scripts/embed_local_rtp.py Yume-unsigned.ipa /path/to/rtp Yume-personal.ipa
```

## 测试

```bash
Scripts/verify_pretest.sh
swift test --package-path YumeCore
```

`verify_pretest.sh` 生成 12 个自有 ZIP，覆盖上列各类引擎的导入及入口解析。网页样本只验证宿主路由，不包含 MV、MZ 或 TyranoScript 的引擎代码。手动执行 `Check game import and iOS host` 可在临时模拟器宿主测试导入及 WKWebView 跨重启存档。该宿主不链接原生解释器。RGSS 设备样本的 `RTP OK` 只说明成功加载了一张标准图片。

原生引擎最终仍需在真机上用有合法使用权的最小样本验证：启动、首帧、输入、音频、存档、前后台切换和退出。

## 法律与内容边界

Yume 只提供兼容运行能力。请仅导入自己有权使用的游戏和运行时资源。各第三方组件保留其原许可证，许可证原文位于对应 `ThirdParty` 源码目录，并在 App 的开源许可页面展示。

## 许可证

Yume 自有代码按 AGPL-3.0-or-later 发布；第三方组件按各自许可证发布。依赖版本、源码地址和固定提交记录在 `ThirdParty/RuntimeDependencies.lock.json`。
