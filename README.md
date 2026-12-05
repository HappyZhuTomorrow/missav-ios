# MissAV for iOS

原生 SwiftUI 首页，支持 iOS / iPadOS 26.0 及以上版本。当前版本为 1.0.0（构建 4）。

如果影片没有公开直链，App 会从当前影片文档和主播放器框架实际收到的响应中识别 HLS 播放列表，保留地址中的签名参数。需要初始化时会短暂静音准备媒体，取得片源后由 AVPlayer 播放。

首页从站点当前页面读取封面、标题、时长与栏目。遇到站点验证时，App 会显示原始页面供用户操作。播放页统一使用 AVPlayer 和 AVPlayerViewController。App 在后台读取当前站点会话可访问的影片地址。直连失败时，App 会通过设备回环接口重试媒体请求，沿用该影片的会话和来源信息。无法取得兼容媒体流或内容许可证时，播放页显示原因。

## 构建

在 macOS 安装 Xcode 26 和 XcodeGen，运行 `xcodegen generate` 后打开 `MissAV.xcodeproj`。

推送到 `main` 或手动运行 GitHub Actions 中的 **Build IPA** 即可构建。下载 **MissAV-device-IPA** 产物并解压，可获得 `MissAV-1.0.0.ipa`。该包未使用 Apple 开发者证书签名，安装到普通设备前需要使用自己的 Apple 开发者身份重签。
