---
name: codex-model
description: 查看或切换 tuna (Codex) 使用的模型及推理强度。
---

先确认用户已明确批准本次启用调用 Codex。获批后用 `codex_approved: true` 调用 `codex_autopilot_list_models`，展示当前选择、可用模型和实际支持的推理强度。由用户决定后再以同一批准参数调用 `codex_autopilot_set_model`。省略强度时使用所选模型的默认值。缓存不可用时，提示用户先登录并初始化本机 Codex CLI。
