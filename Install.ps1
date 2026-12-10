[CmdletBinding()]
param([string]$PluginParent)
$ErrorActionPreference = 'Stop'
if (!$PluginParent) {
    $antigravityData = Join-Path $env:USERPROFILE '.gemini\antigravity'
    $agyConfig = Join-Path $env:APPDATA 'AGY Lab\gemini\config'
    $PluginParent = Join-Path $env:USERPROFILE '.gemini\config\plugins'
    if (![IO.Directory]::Exists($antigravityData) -and [IO.Directory]::Exists($agyConfig)) {
        $PluginParent = Join-Path $agyConfig 'plugins'
    }
}
$source = Join-Path $PSScriptRoot 'tuna'
$manifest = Get-Content -LiteralPath (Join-Path $source 'plugin.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ($manifest.name -ne 'tuna') { throw 'The package does not contain the tuna plugin.' }
$destination = Join-Path $PluginParent 'tuna'
if ([IO.Directory]::Exists($destination) -or [IO.File]::Exists($destination)) {
    throw "An installation already exists at $destination. Move it aside before installing this package."
}
[void][IO.Directory]::CreateDirectory($PluginParent)
$stage = Join-Path $PluginParent ('.tuna-install-' + [guid]::NewGuid().ToString('N'))
Copy-Item -LiteralPath $source -Destination $stage -Recurse
[IO.Directory]::Move($stage, $destination)
"Installed $($manifest.name) $($manifest.version) to $destination"
'Restart AGY Lab / Antigravity to load the plugin.'
