# tuna

tuna 让 Claude Code、Antigravity 等 AI 开发工具调用 Codex。配置好 MCP 和 Skill 后，宿主可在搜索资料、编写代码和运行测试时自动把任务交给 Codex。用户可以根据任务选择本机 Codex 支持的模型和推理强度。codex-CLI 要已登录，本机要有模型缓存。查看模型列表可以离线完成，实际搜索、写代码或跑测试需要 CLI 能连接模型服务。项目授权：首次在某个项目运行工单时，需要确认工作目录。Git 仅用于 Git 回滚，Node.js、Python 等依赖由项目决定。用户可以在每个项目运行前自主评判是否调用Codex
当前提供 Windows 上的 AGY Lab / Antigravity 安装包。Claude Code 可按下文手动接入但是效果实测。

[下载 Windows 安装包（v0.2.4）](./tuna-0.2.4-windows.zip)

## AGY Lab / Antigravity

解压 Windows ZIP，运行 `Install.cmd`，重启宿主。需要 Windows PowerShell 5.1、已登录的 Codex CLI 和本机模型缓存。实际工单还需要 Codex CLI 能连上模型服务。

打开项目后，可以说「用 tuna 查看当前 Codex 模型」，或让 tuna 在你授权的项目目录内实现功能并运行测试。首次使用某个项目时，宿主需要确认目录授权。Git 回滚还需要 Git。安装路径及回滚条件见[插件说明](tuna/README.md)。

每次启用 tuna，Antigravity 会先问「这次允许 tuna 调用 Codex 吗？」。批准后才会列出模型，等你选择或确认沿用。拒绝或跳过时，Antigravity 直接继续原任务。普通后续消息沿用本次决定，明确再次启用时会重新询问。Word 和 PowerPoint 的制作、编辑、排版、审阅及转换始终由 Antigravity 完成。

Antigravity 如果返回 `HTTP 400 INVALID_MEDIA`，在新会话中打开存放文件的本地项目，发送纯文字工单和文件名。非 Office 的 Codex 工单可以通过 `input_files` 提供项目内相对路径。

## Claude Code 手动接入

在 Windows PowerShell 中切到解压后的目录，再注册同一个 MCP 服务：

```powershell
$bridge = (Resolve-Path -LiteralPath '.\tuna\scripts\codex-mcp-server.ps1').Path
claude mcp add --transport stdio --scope user tuna -- powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$bridge"
claude mcp get tuna
```

把 `tuna/skills/` 下的两个技能目录安装到项目的 `.claude/skills/`。将 [tuna 的委派规则](tuna/rules/AGENTS.md)合并到项目的 `CLAUDE.md`，让 Claude Code 在打开该项目时知道哪些任务该交给 tuna。已有项目说明可继续保留。

[Claude Code 的 MCP 配置文档](https://code.claude.com/docs/en/mcp) · [技能文档](https://code.claude.com/docs/en/skills)

## 当前验证范围

已通过 Windows 下的隔离安装、MCP、模拟工单、续接、取消、超时和 Git 回滚测试。真实 Codex CLI 能启动工单并返回线程 ID。本机的真实模型请求曾超时，完整宿主任务仍待验证。[详细验证记录](验证记录.md)
