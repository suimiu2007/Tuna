---
name: codex-model
description: 查看或切换 tuna (Codex) 使用的模型及推理强度。
---

调用 `codex_autopilot_list_models`，展示当前选择、可用模型和该模型实际支持的推理强度。由用户决定后再调用 `codex_autopilot_set_model`。省略强度时使用所选模型的默认值。缓存不可用时，提示用户先登录并初始化本机 Codex CLI。
