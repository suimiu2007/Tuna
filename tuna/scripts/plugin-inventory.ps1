function Get-AntigravityPlugins([string[]]$WorkspacePaths) {
    $personalConfig = Join-Path $env:USERPROFILE '.gemini\config'
    $hostData = Join-Path $env:USERPROFILE '.gemini\antigravity'
    $agyRoot = Join-Path $env:APPDATA 'AGY Lab\gemini'
    if (Test-InPath $script:PluginRoot $agyRoot) {
        $personalConfig = Join-Path $agyRoot 'config'
        $hostData = Join-Path $agyRoot 'agy-lab'
    }
    $dataParent = Split-Path -Parent $script:DataRoot
    if ((Split-Path -Leaf $dataParent) -eq 'plugin_data') {
        $hostData = Split-Path -Parent $dataParent
    }

    $directories = @(
        @{ path = (Join-Path $hostData 'builtin\plugins'); scope = 'builtin' }
        @{ path = (Join-Path $personalConfig 'plugins'); scope = 'personal' }
    )
    foreach ($workspace in $WorkspacePaths) {
        if ($workspace -notmatch '^[A-Za-z]:[\\/]') { continue }
        $directories += @{ path = (Join-Path $workspace '.agents\plugins'); scope = 'workspace' }
    }
    try { $settings = (Read-Json (Join-Path $personalConfig 'config.json')).plugins }
    catch { $settings = $null }
    $plugins = @{}
    foreach ($directory in $directories) {
        foreach ($plugin in Get-ChildItem -LiteralPath $directory.path -Directory -ErrorAction SilentlyContinue) {
            $id = $plugin.Name
            if ($id -notmatch '^[a-z0-9][a-z0-9_.-]{0,62}$') { continue }
            $manifest = $null
            foreach ($entry in @('.antigravity-plugin\plugin.json','plugin.json','.gemini-plugin\plugin.json')) {
                try { $manifest = Read-Json (Join-Path $plugin.FullName $entry) } catch {}
                if ($manifest) { break }
            }
            if (!$manifest) { continue }
            $enabled = $manifest.disabled -ne $true
            if ($settings) {
                $preference = $settings.PSObject.Properties[$id].Value.enabled
                if ($preference -is [bool]) { $enabled = $preference }
            }
            if (!$enabled) { [void]$plugins.Remove($id); continue }
            $name = $manifest.displayName
            if ($name -isnot [string] -or $name -notmatch '^[\p{L}\p{M}\p{N} ._-]{1,80}$') { $name = $id }
            $plugins[$id] = @{ id = $id; name = $name; scope = $directory.scope }
        }
    }
    if (!$plugins.ContainsKey('tuna') -and (!$settings -or $settings.tuna.enabled -ne $false)) {
        $plugins['tuna'] = @{ id = 'tuna'; name = 'tuna'; scope = 'active' }
    }
    $plugins.Values | Sort-Object { $_.id }
}
