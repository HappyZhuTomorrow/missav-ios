# MissAV for iOS

原生 SwiftUI 首页，支持 iOS / iPadOS 26.0 及以上版本。当前版本为 1.0.0（构建 2）。

首页从站点当前页面读取封面、标题、时长与栏目。遇到站点验证时，App 会显示原始页面供用户操作。点开影片后，App 优先用 AVKit 播放可用的直链或 HLS 播放列表。依赖站点会话的视频在影片详情内播放，HTML 视频由 SwiftUI 控制播放、暂停、进度与全屏，嵌入式播放器保留自身控件。右上角的播放选项可以手动打开原网页，也可以切回 App 播放器。

## 构建

在 macOS 安装 Xcode 26 和 XcodeGen，运行 `xcodegen generate` 后打开 `MissAV.xcodeproj`。

推送到 `main` 或手动运行 GitHub Actions 中的 **Build IPA** 即可构建。下载 **MissAV-device-IPA** 产物并解压，可获得 `MissAV-1.0.0.ipa`。该包未使用 Apple 开发者证书签名，安装到普通设备前需要使用自己的 Apple 开发者身份重签。
