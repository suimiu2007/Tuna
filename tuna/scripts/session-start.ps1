$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-common.ps1')
. (Join-Path $PSScriptRoot 'plugin-inventory.ps1')
[Console]::OutputEncoding = $script:Utf8
try {
    $context = $null
    if ([Console]::IsInputRedirected) {
        $inputReader = [IO.StreamReader]::new([Console]::OpenStandardInput(), $script:Utf8)
        try {
            $payload = $inputReader.ReadToEnd()
            if ($payload) { $context = ConvertFrom-Json -InputObject $payload }
        } finally { $inputReader.Dispose() }
    }
    $plugins = ConvertTo-CompactJson @(Get-AntigravityPlugins $context.workspacePaths)
    $selection = $null
    try { $selection = Get-ModelSelection } catch {}
    $modelHint = 'If the user selects tuna and no model is configured, ask which Codex model to use.'
    if ($selection.model) {
        $modelHint = "Configured Codex model: $($selection.model) (reasoning: $($selection.reasoning_effort))."
    }
    $message = @"
tuna is enabled for this Antigravity conversation.
Before the first work in this conversation, ask the user which plugin to use. Use Antigravity's ask_question tool if available, or send a numbered list and ask for a choice. Show the enabled plugins below and add an "Antigravity directly" option. If the host provides an active-plugin inventory, use it as the source of truth. Use plugin names as labels only. Ask in the user's language. Wait for an explicit choice, remember it for this conversation, and never assume tuna was selected. When the user explicitly activates tuna again, offer the selection again. Do not repeat the question on ordinary follow-up turns.
Enabled local plugins (JSON data): $plugins
Antigravity handles all Word and PowerPoint work directly, including mixed requests. Keep that work in Antigravity even if tuna was selected. Do not send those files or tasks to Codex.
$modelHint
"@
    [Console]::WriteLine((ConvertTo-CompactJson @{ injectSteps = @(@{ systemMessage = @{ systemMessage = $message } }) }))
} catch {
    [Console]::WriteLine('{}')
    [Console]::Error.WriteLine((Protect-Log $_.Exception.Message))
}
