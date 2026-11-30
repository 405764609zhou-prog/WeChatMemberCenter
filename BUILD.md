# iOS ARM64 工程构建

`.github/workflows/build-arm64.yml` 使用 GitHub 的 `macos-15` 运行器和 Xcode 16.4。会员、复购和周榜共同编进 `WeChatMemberCenter.dylib`，面向 iOS 14.0 及以上系统的 ARM64 设备。

## 仓库布局

以当前测试源码包为仓库根目录，保留下面的相对路径。

```text
.github/workflows/build-arm64.yml
WeChatPointsTweak/Makefile
Repurchase/
tools/run-member-center-smoke.sh
```

## 运行和下载

在已授权的私有 GitHub 仓库中，工作流进入默认分支后，可以在 **Actions → Build Member Center for iOS ARM64 → Run workflow** 手动运行。成功后，在该次运行的 **Artifacts** 下载 `member-center-ios-arm64-unsigned`，其中只有 `WeChatMemberCenter.dylib`。产物保留 5 天。

动态库为未签名的工程构建。工作流检查 Mach-O 文件类型、ARM64 架构、iOS 目标、最低系统版本、签名状态和三个业务模块的核心类，并将 SHA-256 写入日志。模拟器测试使用同一套源码和独立测试数据，覆盖本地记账、复购读取、脱敏周榜和原生导航。发布前还需验证签名、微信真机加载和在线 AI。

[GitHub 手动运行工作流文档](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow) · [macOS 运行器的 Xcode 与 SDK 清单](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-arm64-Readme.md)
