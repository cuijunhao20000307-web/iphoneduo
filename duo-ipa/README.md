# Duo IPA 适配 0.1.0 Beta 1

独立 iOS SwiftUI 测试应用，使用独立 bundle ID，不替换旧 Force Duo 或其还原数据。
技术参考：https://github.com/patriot1889/patch-ipa-duo （原项目为 macOS 工具；本项目独立实现，不复制其源码）。
ZIPFoundation 0.9.19 用于 ZIP 文件处理。

## 使用
1. 从 Actions 下载未签名的本工具 IPA，使用有效签名安装。
2. 导入有权修改、未加密且符合测试版限制的原始 IPA。
3. 工具创建新副本，将主程序的 LC_BUILD_VERSION SDK 提升至 27.1，更新 Info.plist 的 DTSDKName，并检查修改文件的 ZIP 校验与读回结果。
4. 导出副本，使用合法有效的签名重新签名，再安装测试。原始 IPA 不变。

不修改最低系统版本、设备族、bundle ID、entitlements 或其他应用；不解密、不注入、不绕过签名或系统沙盒。不能直接适配已经安装的 App Store 应用。仅限单架构 ARM64/ARM64e、有场景配置且无嵌套 App 或扩展的 IPA。框架维持原样。IPA 上限 2 GB，主程序解压上限 128 MB。输出验证仅针对 ZIP 结构及两处修改，不保证应用可启动、全屏、游戏音频或兼容性。iOS 27.3 真机仍待验证。
