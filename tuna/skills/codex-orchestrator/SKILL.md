---
name: codex-orchestrator
description: 当用户需要搜索资料、编写或修改项目代码、构建或运行测试时，将任务调度给 Codex，并核对结果。
---

1. 确认工作目录，首次授权后调用 `codex_autopilot_allow_workdir`。使用 `codex_autopilot_list_models` 检查当前模型，按用户选择更新。
2. 工单写明用户目标、已有上下文、允许修改的位置、验收标准和验证命令。使用 `code_write`、`project_exec`、`research_scrape` 或 `review`。网页原文保存到项目的 `.codex-autopilot/outputs/`，工单和日志中避免密钥。
3. 通过 `codex_autopilot_run` 提交工单。使用 `codex_autopilot_status` 查询 `job_id`，长轮询建议 20 秒。中止时用 `codex_autopilot_cancel`。
4. 完成后阅读变更报告和关键文件，核对运行的验证。涉及删除、配置、依赖或大量改动时可发起独立只读评审。
5. 可续接的故障或验收不通过时，向同一线程的 `codex_autopilot_resume` 传入具体修正指导，遵守剩余轮次。需要用户决策时，汇报完成项、尝试、卡点和选项。
