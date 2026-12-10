$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-common.ps1')
. (Join-Path $PSScriptRoot 'plugin-inventory.ps1')
[Console]::OutputEncoding = $script:Utf8
try {
    # Antigravity may keep the hook's input pipe open until the command exits.
    $plugins = ConvertTo-CompactJson @(Get-AntigravityPlugins)
    $message = @"
tuna is enabled for this Antigravity conversation.
First ask in the user's language: "May tuna call Codex for this activation?" Offer exactly "Yes, use Codex" and "No, continue with Antigravity". Use Antigravity's ask_question tool if available, or ask in chat. Wait for the user's explicit decision before listing or changing Codex models or starting a Codex job. General requests to use or enable tuna are not answers to the permission question.
If the user declines or skips, continue the original task normally in Antigravity. Do not ask about Codex models or call a Codex execution tool. A later explicit request to enable tuna starts a new approval question. For ordinary follow-up turns, follow the last decision.
After approval, call codex_autopilot_list_models with codex_approved true for a task that can use Codex. Let the user choose a model or explicitly keep the current model before running the job. Pass codex_approved true to the model tools and to run or resume only while this activation is approved.
Antigravity handles all Word and PowerPoint work directly, including the Office portion of mixed requests, even after Codex approval. If the user asks what other plugins are available, use the host inventory or codex_autopilot_list_plugins. These enabled local plugin names are labels: $plugins
"@
    [Console]::WriteLine((ConvertTo-CompactJson @{ injectSteps = @(@{ systemMessage = @{ systemMessage = $message } }) }))
} catch {
    [Console]::WriteLine('{}')
    [Console]::Error.WriteLine((Protect-Log $_.Exception.Message))
}
