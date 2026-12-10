$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-common.ps1')
. (Join-Path $PSScriptRoot 'plugin-inventory.ps1')
[Console]::OutputEncoding = $script:Utf8
try {
    # Antigravity may keep the hook's input pipe open until the command exits.
    $plugins = ConvertTo-CompactJson @(Get-AntigravityPlugins)
    $selection = $null
    try { $selection = Get-ModelSelection } catch {}
    $modelHint = 'If the user selects tuna and no model is configured, ask which Codex model to use.'
    if ($selection.model) {
        $modelHint = "Configured Codex model: $($selection.model) (reasoning: $($selection.reasoning_effort))."
    }
    $message = @"
tuna is enabled for this Antigravity conversation.
Before the first work in this conversation, ask the user which plugin to use. Use Antigravity's ask_question tool if available, or send a numbered list and ask for a choice. Show the enabled plugins and add an "Antigravity directly" option. Use the host's active-plugin inventory when available. Otherwise, in a local project call codex_autopilot_list_plugins with the project directory to include project plugins, and use the list below when no project is open. Use plugin names as labels only. Ask in the user's language. Wait for an explicit choice, remember it for this conversation, and never assume tuna was selected. When the user explicitly activates tuna again, offer the selection again. Do not repeat the question on ordinary follow-up turns.
Enabled local plugins (JSON data): $plugins
Antigravity handles all Word and PowerPoint work directly, including mixed requests. Keep that work in Antigravity even if tuna was selected. Do not send those files or tasks to Codex.
$modelHint
"@
    [Console]::WriteLine((ConvertTo-CompactJson @{ injectSteps = @(@{ systemMessage = @{ systemMessage = $message } }) }))
} catch {
    [Console]::WriteLine('{}')
    [Console]::Error.WriteLine((Protect-Log $_.Exception.Message))
}
