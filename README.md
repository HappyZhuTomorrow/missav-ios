# MissAV for iOS

原生 SwiftUI 首页，支持 iOS / iPadOS 26.0 及以上版本。当前版本为 1.0.0（构建 1）。

首页从站点当前页面读取封面、标题、时长与栏目。遇到站点验证时，App 会显示原始页面供用户操作。点开影片后，公开的直连媒体由 AVKit 播放；依赖网页会话的影片保留站点播放器。可以从播放页右上角切换到网页播放器。

## 构建

在 macOS 安装 Xcode 26 和 XcodeGen，运行 `xcodegen generate` 后打开 `MissAV.xcodeproj`。

推送到 `main` 或手动运行 GitHub Actions 中的 **Build and test IPA** 即可构建。下载 **MissAV-device-IPA** 产物并解压，可获得 `MissAV-1.0.0.ipa`。该包未使用 Apple 开发者证书签名，安装到普通设备前需要使用自己的 Apple 开发者身份重签。

工作流使用本地合成视频在 iPhone 模拟器上检查首页、详情导航、系统播放器与网页播放入口。
