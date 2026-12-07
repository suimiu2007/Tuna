# tuna 0.2.0

适用于 Windows 上的 AGY Lab / Antigravity。需要 Windows PowerShell 5.1、已登录的 Codex CLI 和本机模型缓存。Git 回滚还需要 Git。

解压安装包并运行 `Install.cmd`，然后重启 AGY Lab / Antigravity。检测到 AGY Lab 时，安装到 `%APPDATA%\AGY Lab\gemini\config\plugins\tuna`。其他情况下，安装到 `%USERPROFILE%\.gemini\config\plugins\tuna`。安装脚本保留已有安装及配置。若两者并存，也可运行 `Install.ps1 -PluginParent <插件父目录>` 选择目标，或通过 Antigravity CLI 从解压后的 `tuna` 目录安装。

首次使用时，在 Antigravity 中查看 Codex 模型并选择模型和推理强度。如果插件未单独设置，桥接服务尝试读取 Codex 主配置中的顶层模型。除了 AGY Lab 的默认草稿目录，项目目录须经用户确认后加入白名单。白名单与回滚的确认由 Antigravity 传入，桥接服务无法独立验证用户身份。

插件提供八个 MCP 工具，覆盖运行、续接、查询、取消、模型查询与切换、工作目录授权和 Git 工作区回滚。只读评审强制使用只读沙箱。单个线程最多由 Antigravity 续接三次。抓取文本视为不可信数据，返回的模型文本附带标记。

任务目录保存工单、日志和快照，在桥接启动时清理七天前已完成的任务。快照排除重解析点和常见构建目录。Git 回滚需要不超过 50 MB 的完整基线、匹配的 HEAD 与索引、以及任务完成后未发生额外变化的受影响文件。回滚按文件恢复，保留 Git 提交和暂存区。
