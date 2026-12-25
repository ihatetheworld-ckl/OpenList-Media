<div align="center">

# OpenList Media

**简体中文** | [English](./README_EN.md)

多端原生高码率私人影院播放器：内置无头 OpenList 引擎、夸克 / 115 网盘扫码接入、TMDB + Workers AI 海报墙、4K Remux 并发预取代理、原画局域网投屏与端到端加密云同步。

</div>

---

## 核心特性

- **多网盘免 Cookie 扫码接入**
  - **夸克网盘**：内置网页扫码登录，自动获取并添加/更新 Cookie，全程无需手动抓包。
  - **115 网盘**：支持防踢 `tv` 通道扫码登录与手动 Cookie 兜底，内置 `/p/` 防 `403` 代理与温和的 2 路分片预取。
  - 任一端添加或更新存储驱动后，可通过端到端加密云同步自动刷新至其余客户端。

- **80GB+ 4K UHD Remux 流畅直出**
  - 全端内置回环并发分片预取代理（`4 MB × 8` LRU 缓存）与 `libmpv` 高码率解复用缓存调优，大幅减少高码率原盘起播等待与卡顿缓冲。

- **TMDB + Workers AI 海报墙（`v5` 刮削引擎）**
  - 基于 Cloudflare D1 缓存自动刮削海报、背景图、简介、类型与演职人员信息。
  - 支持电影合集分组 Tab（如 `DVD-REMUX` / `蓝光REMUX`）、剧集多画质版本切换器（`4K` / `1080P`）、自然集数排序、多收藏媒体库路径标识，以及跨设备同步的手动修正匹配。

- **原画局域网投屏与全编码字幕同步**
  - 支持自研 Android TV 原生接收端（`5249` 端口秒发现）以及 DLNA / AirPlay 投屏。
  - 内置本地 HTTP Range 中继与类 Apple TV 投屏遥控器页面，支持外挂与内封全编码字幕同步投屏及远程选轨。

- **端到端加密云同步**
  - 基于 `PBKDF2 + AES-256-GCM` 加密同步存储配置、收藏媒体库目录、TMDB 匹配覆盖与多端播放历史 / 继续观看进度。

- **原生级 iOS 沉浸播放体验**
  - 进入播放页默认横屏（根视图纯淡入叠层，无模态卡片多次旋转），退出时纯黑幕布遮罩非阻塞销毁并平滑转回竖屏，消除闪烁。
  - 修复 MoltenVK 在横竖屏切换后的渲染尺寸同步问题，确保画面始终居中无裁切。
  - 按媒体记忆「适应 / 铺满」偏好，下次进入首帧即按记忆模式渲染。
  - 铺满全屏模式下联动启用 ASS / SRT / PGS（图形字幕）防裁切优化，并提供字幕位置微调（上移 / 恢复默认 / 下移）。
  - 支持长按 `2×` 倍速、横屏左半屏上下滑动调亮度 / 右半屏上下滑动调音量、全透明上下控制栏与统一渐显/渐隐动画。
  - 顶栏收束为「倍速 + 播放详情（感叹号）+ 更多菜单（图标+文字）」，播放详情浮层采用深色高不透明卡片且无滚动条；底部 Tab 栏移除独立搜索并集成进「媒体库」页。

- **桌面端「曜石影院」体验**
  - Windows 与 macOS 统一采用深色曜石影院（Obsidian Cinema）界面与行内即时搜索。
  - Windows 客户端支持便携模式，数据、缓存与 WebView2 用户目录默认存放在 `OpenList.exe` 同级目录。

---

## 支持平台与项目架构

| 目录 | 平台 / 组件 | 技术栈与说明 |
| --- | --- | --- |
| [`ipad-app/`](./ipad-app) | iOS & iPadOS | SwiftUI + iOS 26 Liquid Glass + `libmpv`（MoltenVK / VideoToolbox HDR 硬解）+ 投屏遥控器 + 媒体库内嵌搜索 |
| [`mac-app/`](./mac-app) | macOS | SwiftUI + 深色 `WKWebView` 曜石影院界面（`MacDesktopBridgeServer`）+ 内置 `openlist` 核心 + IINA / mpv IPC + 投屏与字幕同步 |
| [`windows-app/`](./windows-app) | Windows | WPF + WebView2 曜石影院界面 + `libmpv` + 便携模式 + 局域网投屏 + 云同步 |
| [`tvos-app/`](./tvos-app) | Apple TV (tvOS) | 原生 `OpenListTV` + 硬件配置探测自动调优 + 分层 App Icon 与 Top Shelf 品牌资源 |
| [`android-app/`](./android-app) | Android | Jetpack Compose Material 3 Expressive + 悬浮胶囊底栏 + `libmpv` + 扫码接入 |
| [`android-tv-receiver/`](./android-tv-receiver) | Android TV 接收端 | 原生 `OpenList TV` 投屏接收端（`5249` 端口秒发现、原画直出、多编码字幕同步与远程选轨） |
| [`sync-worker/`](./sync-worker) | Cloudflare 云后端 | Cloudflare Worker + D1 REST 服务（`openlist-sync`），负责加密同步存储配置、设置、刮削缓存与多端进度 |

---

## 本地忽略的二进制与凭据文件

受限于仓库体积与安全策略，以下构建产物、字体与本地凭据已通过 [`.gitignore`](./.gitignore) 忽略，本地编译前需自行准备：

- **内置 OpenList 核心库 / 可执行文件**：
  - `ipad-app/OpenListiPad/Vendor/OpenList/libopenlist.a`（头文件 `libopenlist.h` 已保留在仓库）
  - `tvos-app/OpenListTV/Vendor/OpenList/libopenlist.a`
  - `android-app/app/src/main/jniLibs/arm64-v8a/libopenlist.so`
  - `mac-app/OpenList.app/`（含 `Contents/Resources/openlist`）
  - `windows-app/runtime/` 及 `windows-app/bin/`、`windows-app/obj/`、`windows-app/publish/`
- **中文字幕回退字体**：
  - `ipad-app/OpenListiPad/Fonts/*.ttf`、`tvos-app/OpenListTV/Fonts/*.ttf`、`android-app/app/src/main/assets/fonts/*.ttf`（如 `STHEITI.ttf`）
- **本地种子数据与敏感凭据**：
  - `ipad-app/OpenListiPad/SeedData/`、`tvos-app/OpenListTV/SeedData/`、`android-app/app/src/main/assets/seed/`
  - `.env`、`.env.*`、`.dev.vars`、`sync_session.json`、`admin_password.txt`、`*.db`、`*.dpapi`
