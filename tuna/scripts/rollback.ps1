function Restore-FileCopy([string]$Source, [string]$Target, [bool]$Replace) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Target))
    $temp = Join-Path ([IO.Path]::GetDirectoryName($Target)) ('.codex-autopilot-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::Copy($Source, $temp)
        if ($Replace) { [IO.File]::Replace($temp, $Target, [NullString]::Value) }
        else { [IO.File]::Move($temp, $Target) }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}
function Invoke-Rollback($Arguments) {
    if (!$Arguments.confirmed) { throw 'CONFIRMATION_REQUIRED: the user must approve rollback.' }
    Use-DataLock {
        $state = Get-JobState $Arguments.job_id
        if ($state.state -ne 'finished') { throw 'WORKDIR_BUSY: wait for the job to finish.' }
        $dir = Get-JobPath $state.job_id
        $workdir = Get-SafeWorkdir $state.workdir
        Assert-WorkspaceIdle $workdir
        $before = Read-Json (Join-Path $dir 'baseline.json')
        $after = Read-Json (Join-Path $dir 'after.json')
        $report = Read-Json (Join-Path $dir 'changes_report.json')
        $zip = Join-Path $dir 'baseline.zip'
        if (!$before.git.head -or !$after -or !$report -or ![IO.File]::Exists($zip)) {
            throw 'ROLLBACK_UNAVAILABLE: requires a Git workspace with a complete baseline archive (50 MB limit).'
        }
        $req = Read-Json (Join-Path $dir 'request.json')
        $git = Get-GitBaseline $workdir $req.git_exe
        if (!$git -or $before.git.head -ne $git.head -or $before.git.index_hash -ne $git.index_hash) {
            throw 'ROLLBACK_CONFLICT: Git HEAD or index differs from the baseline.'
        }
        $postHashes = @{}; $preHashes = @{}
        foreach ($item in $after.items) { $postHashes[$item.path] = $item.sha256 }
        foreach ($item in $before.items) { $preHashes[$item.path] = $item.sha256 }
        $plan = @()
        foreach ($name in (@($report.added) + @($report.modified) + @($report.deleted))) {
            $target = [IO.Path]::GetFullPath((Join-Path $workdir $name))
            if ($target -eq $workdir -or !(Test-InPath $target $workdir)) { throw 'ROLLBACK_CONFLICT: invalid recorded path.' }
            Assert-PlainPath $target
            if ([IO.Directory]::Exists($target)) { throw "ROLLBACK_CONFLICT: path is now a directory: $name" }
            $exists = [IO.File]::Exists($target)
            if ($exists -ne $postHashes.ContainsKey($name) -or
                ($exists -and (Get-Sha256 $target) -ne $postHashes[$name])) {
                throw "ROLLBACK_CONFLICT: file changed after the job: $name"
            }
            $plan += @{ path = $name; target = $target; had_post = $exists }
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::OpenRead($zip)
        $stage = Join-Path $dir ('rollback-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($stage)
        $completed = [Collections.Generic.List[object]]::new()
        $retainStage = $false
        try {
            for ($i = 0; $i -lt $plan.Count; $i++) {
                $entry = $plan[$i]
                if ($entry.had_post) {
                    $entry.undo = Join-Path $stage "$i.post"
                    [IO.File]::Copy($entry.target, $entry.undo)
                }
                if ($preHashes.ContainsKey($entry.path)) {
                    $item = $archive.GetEntry($entry.path)
                    if (!$item) { throw "ROLLBACK_CONFLICT: archive entry missing: $($entry.path)" }
                    $entry.restore = Join-Path $stage "$i.pre"
                    [IO.Compression.ZipFileExtensions]::ExtractToFile($item, $entry.restore)
                    if ((Get-Sha256 $entry.restore) -ne $preHashes[$entry.path]) {
                        throw "ROLLBACK_CONFLICT: archive entry changed: $($entry.path)"
                    }
                }
            }
            try {
                foreach ($entry in $plan) {
                    Assert-PlainPath $entry.target
                    if ([IO.File]::Exists($entry.target) -ne $entry.had_post -or
                        ($entry.had_post -and (Get-Sha256 $entry.target) -ne $postHashes[$entry.path])) {
                        throw "ROLLBACK_CONFLICT: path changed during rollback: $($entry.path)"
                    }
                    if ($entry.restore) {
                        Restore-FileCopy $entry.restore $entry.target $entry.had_post
                    } else { [IO.File]::Delete($entry.target) }
                    $completed.Add($entry)
                }
            } catch {
                $failure = $_
                try {
                    for ($i = $completed.Count - 1; $i -ge 0; $i--) {
                        $entry = $completed[$i]
                        Assert-PlainPath $entry.target
                        if ($entry.undo) { Restore-FileCopy $entry.undo $entry.target ([IO.File]::Exists($entry.target)) }
                        else { [IO.File]::Delete($entry.target) }
                    }
                } catch {
                    $retainStage = $true
                    throw "ROLLBACK_RECOVERY_REQUIRED: recovery copies are stored in $stage. $($_.Exception.Message)"
                }
                throw $failure
            }
            @{ job_id = $state.job_id; rolled_back = $true; files = @($plan | ForEach-Object { $_.path }) }
        } finally {
            $archive.Dispose()
            # If recovery itself fails, retain the copies for manual recovery.
            if (!$retainStage) {
                foreach ($file in [IO.Directory]::EnumerateFiles($stage)) { [IO.File]::Delete($file) }
                [IO.Directory]::Delete($stage)
            }
        }
    }
}
