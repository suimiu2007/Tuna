# tuna 0.2.4

适用于 Windows 上的 AGY Lab / Antigravity。需要 Windows PowerShell 5.1、已登录的 Codex CLI 和本机模型缓存。Git 回滚还需要 Git。

解压安装包并运行 `Install.cmd`，然后重启宿主。官方 Antigravity 的安装目录为 `%USERPROFILE%\.gemini\config\plugins\tuna`。仅检测到 AGY Lab 时，安装到 `%APPDATA%\AGY Lab\gemini\config\plugins\tuna`。两者并存时默认安装到官方 Antigravity，可用 `Install.ps1 -PluginParent <插件父目录>` 改选目标。升级前先将已有的 `tuna` 目录移出 `plugins`，再运行安装脚本。

首次使用时，在 Antigravity 中查看 Codex 模型并选择模型和推理强度。如果插件未单独设置，桥接服务尝试读取 Codex 主配置中的顶层模型。除了 AGY Lab 的默认草稿目录，项目目录须经用户确认后加入白名单。白名单与回滚的确认由 Antigravity 传入，桥接服务无法独立验证用户身份。

启用了 tuna 的 Antigravity 新会话会在首条消息后询问是否允许调用 Codex。用户批准后才列出模型并等待确认。拒绝或跳过时，Antigravity 继续原任务。已有会话里显式说「启用 tuna」会重新询问。插件开关本身没有会话钩子，审批在对话中进行。

MCP 客户端在用户明确批准当前启用后，才能为 `list_models`、`set_model`、`run` 和 `resume` 传入 `codex_approved: true`。桥接会拒绝缺少批准或显式拒绝的请求。可用插件仍可通过 `list_plugins` 查看。

Word 和 PowerPoint 的制作、编辑、排版、审阅及转换由 Antigravity 直接完成。明确涉及这些文件类型的 Codex 工单会收到 `HOST_OFFICE_TASK`。其他工单仍可使用 `input_files`，例如 `["notes.txt", "data.csv"]`。

插件提供九个 MCP 工具，覆盖运行、续接、查询、取消、插件列表、模型查询与切换、工作目录授权和 Git 工作区回滚。只读评审强制使用只读沙箱。单个线程最多由 Antigravity 续接三次。抓取文本视为不可信数据，返回的模型文本附带标记。

如果 Antigravity 报 `HTTP 400 INVALID_MEDIA`，将文件放到本地项目目录，在新的 Antigravity 会话中打开该目录，使用纯文字说明任务和文件名。

任务目录保存工单、日志和快照，在桥接启动时清理七天前已完成的任务。快照排除重解析点和常见构建目录。Git 回滚需要不超过 50 MB 的完整基线、匹配的 HEAD 与索引、以及任务完成后未发生额外变化的受影响文件。回滚按文件恢复，保留 Git 提交和暂存区。
