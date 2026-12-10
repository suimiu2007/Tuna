---
name: codex-orchestrator
description: 用户选用 tuna 后，将搜索资料、编写或修改项目代码、构建和测试调度给 Codex。Word 和 PowerPoint 由 Antigravity 直接处理。
---

1. 确认用户已明确选择 tuna。新会话首次启用或用户明确再次启用时，列出当前已启用的插件，并提供「Antigravity 直接处理」选项。需要时调用 `codex_autopilot_list_plugins`。等待用户选择。Word、PPT 及混合任务里的 Word/PPT 部分直接由 Antigravity 制作、编辑或审阅。
2. 确认工作目录，首次授权后调用 `codex_autopilot_allow_workdir`。使用 `codex_autopilot_list_models` 检查当前模型，按用户选择更新。
3. 工单写明用户目标、已有上下文、允许修改的位置、验收标准和验证命令。使用 `code_write`、`project_exec`、`research_scrape` 或 `review`。网页原文保存到项目的 `.codex-autopilot/outputs/`，工单和日志中避免密钥。
   符合委派条件的本地文件可将相对路径传给 `input_files`。收到 `HOST_OFFICE_TASK` 时，由 Antigravity 直接完成相应 Office 工作。收到 `INVALID_MEDIA` 时，在新会话中打开本地项目，只用纯文字说明任务和文件路径。
4. 通过 `codex_autopilot_run` 提交工单。使用 `codex_autopilot_status` 查询 `job_id`，长轮询建议 20 秒。中止时用 `codex_autopilot_cancel`。
5. 完成后阅读变更报告和关键文件，核对运行的验证。涉及删除、配置、依赖或大量改动时可发起独立只读评审。
6. 可续接的故障或验收不通过时，向同一线程的 `codex_autopilot_resume` 传入具体修正指导，遵守剩余轮次。需要用户决策时，汇报完成项、尝试、卡点和选项。
