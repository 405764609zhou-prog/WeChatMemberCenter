# WeChatMemberCenter 项目工作流规则

1. 路径与环境规范：
   - 项目根目录位于 F:\WeChatMemberCenter，源码位于 F:\WeChatMemberCenter\source。
   - 工具链（Git 与 GitHub CLI）位于 F:\Tools，PATH 已包含 F:\Tools\gh\bin 和 F:\Tools\mingit\cmd。严禁将临时文件、依赖包或缓存写入 C 盘。
   - 编译输出产物统一存放于 F:\WeChatMemberCenter\build。

2. 语言与交互规范：
   - 所有回复、界面说明与提示信息统一使用简体中文。
   - 引用本地文件时，始终提供带 file:// 协议的可点击链接（斜杠格式）。

3. 编码与安全红线（严格遵守）：
   - 零耦合原则：严禁在代码中 hook 或引入微信私有类名（如 CMessageMgr、MMTabBarController 等）。
   - 保护主数据安全：对主插件 wxpoints_data.plist 保持只读，严禁在 AI 层直接读写主数据库。
   - 隐私规范：AI 提示词不包含聊天记录，称呼使用脱敏/友好提取逻辑，不直接拼接手机号或完整公司名。
   - 不使用废弃/违规 API：如 keyWindow、canOpenURL 等。

4. 编译与交付流程：
   - 源码修改后，先执行静态安全核验（符合 tools/selfcheck.py 规范）。
   - 提交代码通过本地已授权的 Git 与 gh CLI 自动完成：
     - 在 F:\WeChatMemberCenter\source 执行 git add / git commit / git push origin main。
     - 使用 gh workflow run 触发云端 "Build Member Center for iOS ARM64"。
     - 轮询等待 GitHub Actions 完成，通过 gh run download 自动拉取 member-center-ios-arm64-unsigned 产物至 F:\WeChatMemberCenter\build。
   - 提取 WeChatMemberCenter.dylib 并同步更新压缩包后向用户汇报。
