$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-common.ps1')
[Console]::OutputEncoding = $script:Utf8
try {
    $selection = Get-ModelSelection
    $message = 'tuna: select a Codex model and reasoning level before the first task.'
    if ($selection.model) {
        $message = "tuna: $($selection.model) (reasoning: $($selection.reasoning_effort))."
    }
    [Console]::WriteLine((ConvertTo-CompactJson @{ injectSteps = @(@{ systemMessage = @{ systemMessage = $message } }) }))
} catch {
    [Console]::WriteLine('{}')
    [Console]::Error.WriteLine((Protect-Log $_.Exception.Message))
}
