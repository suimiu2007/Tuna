$script:Utf8 = [Text.UTF8Encoding]::new($false)
$script:PluginRoot = Split-Path -Parent $PSScriptRoot
$script:DataRoot = $env:PLUGIN_DATA
if (!$script:DataRoot) { $script:DataRoot = Join-Path $env:APPDATA 'AGY Lab\gemini\agy-lab\plugin_data\tuna' }
$script:ScratchRoot = Join-Path $env:APPDATA 'AGY Lab\gemini\agy-lab\scratch'
$script:CodexHome = $env:CODEX_HOME
if (!$script:CodexHome) { $script:CodexHome = Join-Path $env:USERPROFILE '.codex' }
$script:PowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$script:ExcludedDirs = @('.git','node_modules','.venv','dist','build','.codex-autopilot')
$script:Mutex = $null
function ConvertTo-CompactJson($Value) { ConvertTo-Json -InputObject $Value -Depth 32 -Compress }
function Read-Json([string]$Path) {
    if (![IO.File]::Exists($Path)) { return }
    for ($attempt = 0; ; $attempt++) {
        try {
            $stream = [IO.File]::Open($Path, 'Open', 'Read', ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            break
        } catch [IO.IOException] {
            if ($attempt -ge 6) { throw }
            Start-Sleep -Milliseconds 20
        }
    }
    $reader = [IO.StreamReader]::new($stream, $script:Utf8)
    try { ConvertFrom-Json -InputObject $reader.ReadToEnd() } finally { $reader.Dispose() }
}
function Write-Json([string]$Path, $Value) {
    $temp = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    [IO.File]::WriteAllText($temp, (ConvertTo-CompactJson $Value), $script:Utf8)
    try {
        for ($attempt = 0; ; $attempt++) {
            try {
                if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temp, $Path, [NullString]::Value) }
                else { [IO.File]::Move($temp, $Path) }
                break
            } catch [IO.IOException] {
                if ($attempt -ge 6) { throw }
                Start-Sleep -Milliseconds 20
            }
        }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}
function Use-DataLock([scriptblock]$Action) {
    if (!$script:Mutex) {
        $bytes = $script:Utf8.GetBytes([IO.Path]::GetFullPath($script:DataRoot).TrimEnd('\').ToUpperInvariant())
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $name = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '') }
        finally { $sha.Dispose() }
        $script:Mutex = [Threading.Mutex]::new($false, "Local\CodexAutopilot-$name")
    }
    $held = $false
    try {
        try { $held = $script:Mutex.WaitOne(15000) } catch [Threading.AbandonedMutexException] { $held = $true }
        if (!$held) { throw 'DATA_BUSY: timed out obtaining the plugin data lock.' }
        & $Action
    } finally { if ($held) { $script:Mutex.ReleaseMutex() } }
}
function Initialize-Data {
    foreach ($name in @('jobs','threads')) { [void][IO.Directory]::CreateDirectory((Join-Path $script:DataRoot $name)) }
}
function Test-InPath([string]$Path, [string]$Root) {
    $rootPath = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    $Path.Equals($rootPath, 'OrdinalIgnoreCase') -or $Path.StartsWith("$rootPath\", 'OrdinalIgnoreCase')
}
function Assert-PlainPath([string]$Path) {
    $part = $Path
    while ($part) {
        if (([IO.File]::Exists($part) -or [IO.Directory]::Exists($part)) -and
            ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'WORKDIR_NOT_ALLOWED: symbolic links and junctions are not accepted.'
        }
        $part = [IO.Path]::GetDirectoryName($part)
    }
}
function Get-SafeWorkdir([string]$Path, [switch]$AllowNew) {
    if ($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.Substring(2) -match '[:*?"<>|~\x00-\x1f]' -or
        ($Path -split '[\\/]' | Where-Object { $_ -match '^\.\.?$|[ .]$|^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)' })) {
        throw 'WORKDIR_NOT_ALLOWED: provide an absolute local path without dot segments or device names.'
    }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    if ($full.Length -le 2 -or $full -eq $env:USERPROFILE.TrimEnd('\') -or ![IO.Directory]::Exists($full)) {
        throw 'WORKDIR_NOT_ALLOWED: use an existing project directory.'
    }
    foreach ($root in @($script:CodexHome, (Join-Path $env:USERPROFILE '.codex'), (Join-Path $env:USERPROFILE '.gemini'), $env:SystemRoot, $env:ProgramFiles, $script:DataRoot, $script:PluginRoot)) {
        if ($root -and ((Test-InPath $full $root) -or (Test-InPath $root $full))) { throw 'WORKDIR_NOT_ALLOWED: protected directory.' }
    }
    Assert-PlainPath $full
    if ($AllowNew) { return $full }
    $record = Read-Json (Join-Path $script:DataRoot 'allowed-roots.json')
    foreach ($root in (@($script:ScratchRoot) + @($record.roots))) {
        if ($root -and (Test-InPath $full $root)) { return $full }
    }
    throw 'WORKDIR_NOT_ALLOWED: ask the user to approve this directory first.'
}
function Assert-CodexTask([string]$WorkOrder, [string[]]$InputFiles) {
    $officeExtension = '(?i)\.(?:doc[xmb]?|dot[xm]?|rtf|ppt[xm]?|pps[xm]?|pot[xm]?)(?![a-z0-9_])'
    $officeTerms = '(?i)(?<![a-z0-9_])(?:ppt|power\s*point|microsoft\s+word|word\s+(?:document|file|template))(?![a-z0-9_])|\u5e7b\u706f\u7247|\u6f14\u793a\u6587\u7a3f|\u6f14\u793a\u7a3f|\u5fae\u8f6f\u6587\u6863'
    if ($WorkOrder -match $officeExtension -or $WorkOrder -match $officeTerms -or
        $WorkOrder -cmatch '(?<![a-zA-Z0-9_])(?:Word|WORD)(?![a-zA-Z0-9_])' -or
        ($InputFiles -match $officeExtension)) {
        throw 'HOST_OFFICE_TASK: Antigravity must handle Word and PowerPoint work directly.'
    }
}
function Resolve-JobInputFiles([string]$Workdir, [string[]]$Paths) {
    foreach ($reference in $Paths) {
        if ([string]::IsNullOrWhiteSpace($reference) -or $reference -match '^[\\/]|[:*?"<>|~\x00-\x1f]' -or
            ($reference -split '[\\/]' | Where-Object { $_ -match '^\.\.?$|[ .]$|^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)' })) {
            throw 'INVALID_INPUT_FILE: supply a project-relative file path without parent segments or device names.'
        }
        try {
            $full = [IO.Path]::GetFullPath((Join-Path $Workdir $reference))
            if (!(Test-InPath $full $Workdir)) { throw 'The file is outside the project.' }
            Assert-PlainPath $full
            $stream = [IO.File]::Open($full, 'Open', 'Read', 'ReadWrite')
        } catch {
            throw "INVALID_INPUT_FILE: '$reference' must be a readable file inside the project without symbolic links or junctions."
        }
        try {
            if (!$stream.Length) { throw "INVALID_INPUT_FILE: '$reference' is empty." }
        } finally { $stream.Dispose() }
        $full.Substring($Workdir.Length + 1).Replace('\','/')
    }
}
function Get-Models {
    $cache = Read-Json (Join-Path $script:CodexHome 'models_cache.json')
    foreach ($model in $cache.models) {
        if ($model.visibility -ceq 'list' -and $model.slug -match '^[a-zA-Z0-9_.-]+$') {
            [pscustomobject]@{
                slug = $model.slug; display_name = $model.display_name
                default_reasoning_level = $model.default_reasoning_level
                supported_reasoning_levels = @($model.supported_reasoning_levels | ForEach-Object {
                    if ($_ -is [string]) { $_ } else { $_.effort }
                } | Where-Object { $_ -match '^[a-zA-Z0-9_-]+$' })
            }
        }
    }
}
function Resolve-Model([string]$Model, [string]$Effort) {
    $entry = Get-Models | Where-Object { $_.slug -ceq $Model } | Select-Object -First 1
    if (!$entry) { throw 'MODEL_INVALID: choose a model from the local Codex cache.' }
    if (!$Effort) { $Effort = $entry.default_reasoning_level }
    if ($entry.supported_reasoning_levels -cnotcontains $Effort) {
        throw "MODEL_INVALID: allowed reasoning levels: $($entry.supported_reasoning_levels -join ', ')."
    }
    @{ model = $entry.slug; reasoning_effort = $Effort }
}
function Get-ModelSelection {
    $selection = Read-Json (Join-Path $script:DataRoot 'codex-model.json')
    if ($selection) { return (Resolve-Model $selection.model $selection.reasoning_effort) }
    $config = Join-Path $script:CodexHome 'config.toml'
    if (![IO.File]::Exists($config)) { return }
    $values = @{}
    foreach ($line in [IO.File]::ReadLines($config, $script:Utf8)) {
        if ($line -match '^\s*\[') { break }
        if ($line -match '^\s*(model|model_reasoning_effort)\s*=\s*["'']([a-zA-Z0-9_.-]+)["'']\s*(?:#.*)?$') { $values[$Matches[1]] = $Matches[2] }
    }
    if ($values.model) { Resolve-Model $values.model $values.model_reasoning_effort }
}
function Get-CodexExe {
    $exe = Get-Command codex.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($exe) { return $exe.Source }
    $shim = Get-Command codex.cmd -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $folders = @((Join-Path $env:APPDATA 'npm'), (Join-Path $env:LOCALAPPDATA 'Programs\OpenAI\Codex'))
    if ($shim) { $folders = @((Split-Path -Parent $shim.Source)) + $folders }
    foreach ($folder in $folders) {
        $candidate = Join-Path $folder 'codex.exe'
        if ([IO.File]::Exists($candidate)) { return $candidate }
        $vendor = Join-Path $folder 'node_modules\@openai'
        foreach ($arch in @('x86_64-pc-windows-msvc','aarch64-pc-windows-msvc')) {
            foreach ($package in @('codex','codex-win32-x64','codex-win32-arm64','codex\node_modules\@openai\codex-win32-x64','codex\node_modules\@openai\codex-win32-arm64')) {
                $file = Join-Path $vendor "$package\vendor\$arch\codex\codex.exe"
                if ([IO.File]::Exists($file)) { return $file }
            }
        }
    }
    throw 'CODEX_NOT_FOUND: install the Windows Codex CLI and make codex.exe available.'
}
function Join-WindowsArgs([string[]]$Tokens) {
    ($Tokens | ForEach-Object {
        '"' + ($_ -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
    }) -join ' '
}
function Protect-Log([string]$Text) {
    $Text -replace '(?i)\b(?:sk-|gh[pousr]_|github_pat_)[a-z0-9_-]{8,}', '[redacted]' -replace
        '(?i)(\bBearer[ \t]+|\bapi[_-]?key\s*[:=]\s*["'']?)[^\s"'',;]+', '$1[redacted]'
}
function Get-ProcessMatch($ProcessId, $Started) {
    if (!$ProcessId -or !$Started) { return }
    try {
        $proc = Get-Process -Id $ProcessId -ErrorAction Stop
        if ([Math]::Abs(($proc.StartTime.ToUniversalTime() - ([datetime]$Started).ToUniversalTime()).TotalSeconds) -lt 1) { $proc }
    } catch {}
}
function Stop-JobTree($ProcessId, $Started) {
    if (!(Get-ProcessMatch $ProcessId $Started)) { return }
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = Join-Path $env:SystemRoot 'System32\taskkill.exe'
    $info.Arguments = "/PID $([int]$ProcessId) /T /F"
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $stopper = [Diagnostics.Process]::Start($info)
    try {
        $stopper.StandardInput.Close()
        $null = $stopper.StandardOutput.ReadToEndAsync()
        $null = $stopper.StandardError.ReadToEndAsync()
        if (!$stopper.WaitForExit(5000)) { $stopper.Kill(); throw 'Process-tree termination timed out.' }
        if ($stopper.ExitCode -ne 0 -and (Get-ProcessMatch $ProcessId $Started)) { throw 'Unable to terminate the process tree.' }
    } finally { $stopper.Dispose() }
}
function New-FailedResult([string]$Reason, [string]$Detail) {
    @{
        status = 'FAILED'; summary = "tuna: $Reason."
        files_changed = @(); commands_run = @(); verification = ''; security_notes = ''
        discussion_request = @{ blocker = "$($Reason): $Detail"; tried = @(); proposed_options = @() }
        user_escalation = @{ reason = ''; required_user_input = '' }
    }
}
function Test-ResultShape($Value, $Schema) {
    switch ($Schema.type) {
        'string' { return ($Value -is [string] -and (!$Schema.enum -or $Schema.enum -ccontains $Value)) }
        'array' {
            if ($Value -isnot [array]) { return $false }
            foreach ($item in $Value) { if (!(Test-ResultShape $item $Schema.items)) { return $false } }
            return $true
        }
        'object' {
            if ($Value -isnot [pscustomobject] -or @($Value.PSObject.Properties).Count -ne @($Schema.required).Count) { return $false }
            foreach ($key in $Schema.required) {
                if ($key -cnotin $Value.PSObject.Properties.Name -or !(Test-ResultShape $Value.$key $Schema.properties.$key)) { return $false }
            }
            return $true
        }
    }
    $false
}
function Get-Sha256([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '') }
    finally { $sha.Dispose(); $stream.Dispose() }
}
function Get-GitBaseline([string]$Workdir, [string]$GitExe) {
    $folder = $Workdir
    while ($folder -and ![IO.Directory]::Exists((Join-Path $folder '.git')) -and ![IO.File]::Exists((Join-Path $folder '.git'))) {
        $folder = [IO.Path]::GetDirectoryName($folder)
    }
    if (!$folder) { return $null }
    if (!$GitExe) { $GitExe = (Get-Command git.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source }
    if (!$GitExe) { return $null }
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $GitExe
    $info.Arguments = Join-WindowsArgs @('rev-parse','--path-format=absolute','--git-path','index','HEAD')
    $info.WorkingDirectory = $Workdir
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = $script:Utf8
    $git = [Diagnostics.Process]::Start($info)
    try {
        $git.StandardInput.Close()
        $stdout = $git.StandardOutput.ReadToEndAsync()
        $stderr = $git.StandardError.ReadToEndAsync()
        if (!$git.WaitForExit(8000)) { $git.Kill(); return $null }
        if ($git.ExitCode -ne 0 -or !$stdout.Wait(1000) -or !$stderr.Wait(1000)) { return $null }
        $output = $stdout.Result.TrimEnd() -split '\r?\n'
    } finally { $git.Dispose() }
    if ($output.Count -ne 2 -or $output[1] -notmatch '^[0-9a-f]{40,64}$') { return $null }
    $index, $head = $output
    $indexHash = ''
    if ([IO.File]::Exists($index)) { $indexHash = Get-Sha256 $index }
    @{ head = [string]$head; index_hash = $indexHash }
}
function Get-WorkspaceSnapshot([string]$Workdir, [string]$ArchivePath, [string]$GitExe) {
    $entries = [Collections.Generic.List[object]]::new()
    $stack = [Collections.Generic.Stack[string]]::new()
    $stack.Push($Workdir)
    $total = 0L
    while ($stack.Count) {
        foreach ($item in Get-ChildItem -LiteralPath ($stack.Pop()) -Force) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($item.PSIsContainer) {
                if ($item.Name -notin $script:ExcludedDirs) { $stack.Push($item.FullName) }
                continue
            }
            if ($item.Name -eq '.git') { continue }
            $total += $item.Length
            $entries.Add(@{
                path = $item.FullName.Substring($Workdir.Length + 1).Replace('\','/')
                length = $item.Length; sha256 = (Get-Sha256 $item.FullName)
            })
        }
    }
    if ($ArchivePath -and $total -le 50MB) {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::Open($ArchivePath, 'Create')
        try {
            foreach ($entry in $entries) {
                $source = Join-Path $Workdir $entry.path
                Assert-PlainPath $source
                [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $source, $entry.path)
            }
        } finally { $archive.Dispose() }
    }
    @{ items = @($entries.ToArray()); git = (Get-GitBaseline $Workdir $GitExe) }
}
function Get-WorkspaceChanges($Before, $After) {
    $previous = @{}; $current = @{}
    foreach ($item in $Before.items) { $previous[$item.path] = $item.sha256 }
    foreach ($item in $After.items) { $current[$item.path] = $item.sha256 }
    @{
        added = @($current.Keys | Where-Object { !$previous.ContainsKey($_) } | Sort-Object)
        modified = @($current.Keys | Where-Object { $previous.ContainsKey($_) -and $previous[$_] -ne $current[$_] } | Sort-Object)
        deleted = @($previous.Keys | Where-Object { !$current.ContainsKey($_) } | Sort-Object)
        baseline_ref = $Before.git.head
    }
}
function Get-StderrTail([string]$Directory) {
    $log = Join-Path $Directory 'stderr.log'
    if (![IO.File]::Exists($log)) { return '' }
    $stream = [IO.File]::Open($log, 'Open', 'Read', 'ReadWrite')
    try {
        $bytes = [byte[]]::new([Math]::Min(4096, $stream.Length))
        [void]$stream.Seek(-$bytes.Length, 'End')
        $count = $stream.Read($bytes, 0, $bytes.Length)
        $safe = Protect-Log ($script:Utf8.GetString($bytes, 0, $count))
        if ($safe.Length -gt 1700) { return $safe.Substring($safe.Length - 1700) }
        $safe
    } finally { $stream.Dispose() }
}
function Get-JobPath([string]$JobId) { Join-Path (Join-Path $script:DataRoot 'jobs') $JobId }
function Get-ThreadPath([string]$ThreadId) { Join-Path (Join-Path $script:DataRoot 'threads') "$ThreadId.json" }
function Test-RunId([string]$Id) { $Id -match '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' }
