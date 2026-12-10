param([Parameter(Mandatory)][string]$JobDir)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-common.ps1')
$statePath = Join-Path $JobDir 'state.json'
$cancelPath = Join-Path $JobDir 'cancel.request'
$state = $null
$process = $null
$tree = $null
$before = $null
$reason = 'crash'
$deadline = [datetime]::UtcNow
$result = $null
try {
    $req = Read-Json (Join-Path $JobDir 'request.json')
    # Wait for the launcher to commit its PID and the resume ledger.
    $state = Use-DataLock { Read-Json $statePath }
    if (!$state -or $state.state -ne 'running' -or $state.worker_pid -ne $PID) {
        [Console]::Error.WriteLine('Worker state is missing or belongs to another process.')
        exit 1
    }
    $deadline = ([datetime]$state.started_utc).ToUniversalTime().AddSeconds($req.timeout_sec)
    $beforePath = Join-Path $JobDir 'baseline.json'
    $archivePath = Join-Path $JobDir 'baseline.zip'
    $resultPath = Join-Path $JobDir 'last_message.json'
    $schemaPath = Join-Path $PSScriptRoot 'codex-result.schema.json'
    $workdir = Get-SafeWorkdir $req.workdir
    Assert-CodexTask '' $req.input_files
    $null = Resolve-JobInputFiles $workdir $req.input_files
    if (![IO.File]::Exists($cancelPath) -and [datetime]::UtcNow -lt $deadline) {
        $before = Get-WorkspaceSnapshot $workdir $archivePath $req.git_exe
        Write-Json $beforePath $before
    }
    if ([IO.File]::Exists($cancelPath)) { $reason = 'cancelled'; throw 'Cancelled before starting Codex.' }
    if ([datetime]::UtcNow -ge $deadline) { $reason = 'timeout'; throw 'The deadline elapsed before starting Codex.' }

    $tokens = @()
    if ($req.enable_search) { $tokens += '--search' }
    $tokens += 'exec'
    if ($req.thread_id) { $tokens += @('resume', $req.thread_id) }
    else { $tokens += @('-C', $workdir, '-s', $req.sandbox) }
    $tokens += @(
        '-m', $req.model, '-c', ('model_reasoning_effort="{0}"' -f $req.reasoning_effort),
        '-c', ('sandbox_mode="{0}"' -f $req.sandbox), '-c', 'approval_policy="never"',
        '-c', ('sandbox_workspace_write.network_access={0}' -f $req.network.ToString().ToLowerInvariant()),
        '-c', 'sandbox_workspace_write.writable_roots=[]',
        '--skip-git-repo-check', '--json', '--output-schema', $schemaPath, '-o', $resultPath, '-'
    )
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $req.codex_exe
    $info.Arguments = Join-WindowsArgs $tokens
    $info.WorkingDirectory = $workdir
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = $script:Utf8
    $info.StandardErrorEncoding = $script:Utf8
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $info
    Add-Type -Path (Join-Path $PSScriptRoot 'pipe-reader.cs')
    [void]$process.Start()
    try { $tree = [Autopilot.ProcessTree]::TryAttach($process) } catch {}
    $state.codex_pid = $process.Id
    $state.codex_started = $process.StartTime.ToUniversalTime().ToString('o')
    Write-Json $statePath $state
    $stdout = [Autopilot.PipeReader]::Start($process.StandardOutput)
    $stderr = [Autopilot.PipeReader]::Start($process.StandardError)
    $inputStream = $process.StandardInput.BaseStream
    $bytes = [IO.File]::ReadAllBytes((Join-Path $JobDir 'work_order.md'))
    $writing = $inputStream.WriteAsync($bytes, 0, $bytes.Length)
    $events = [IO.StreamWriter]::new((Join-Path $JobDir 'events.jsonl'), $false, $script:Utf8)
    $errors = [IO.StreamWriter]::new((Join-Path $JobDir 'stderr.log'), $false, $script:Utf8)
    $agentMessage = $null
    $reason = 'none'
    $stopAt = $null
    $closed = $false
    try {
        while ($true) {
            if (!$closed -and $writing.IsCompleted) { $inputStream.Dispose(); $closed = $true }
            if ($reason -eq 'none' -and !$process.HasExited) {
                if ([IO.File]::Exists($cancelPath)) { $reason = 'cancelled' }
                elseif ([datetime]::UtcNow -ge $deadline) { $reason = 'timeout' }
                if ($reason -ne 'none') {
                    if ($tree) { $tree.Dispose() }
                    else { Stop-JobTree $state.codex_pid $state.codex_started }
                    $stopAt = [datetime]::UtcNow
                }
            }
            $line = ''
            for ($i = 0; $i -lt 200 -and $stdout.Lines.TryDequeue([ref]$line); $i++) {
                $events.WriteLine((Protect-Log $line))
                try { $event = ConvertFrom-Json -InputObject $line } catch { continue }
                if ($event.type -eq 'thread.started' -and (Test-RunId $event.thread_id) -and !$state.thread_id) {
                    $state.thread_id = $event.thread_id
                    $threadPath = Get-ThreadPath $event.thread_id
                    Use-DataLock {
                        if (![IO.File]::Exists($threadPath)) {
                            Write-Json $threadPath @{
                                thread_id = $event.thread_id; request = $req
                                rounds_used = 0; max_rounds = 3; latest_job = $state.job_id; history = @()
                            }
                        }
                    }
                }
                if ($event.type -eq 'item.completed' -and $event.item.type -eq 'agent_message') { $agentMessage = $event.item.text }
                if ($event.type -match '^[a-zA-Z0-9._-]{1,100}$') { $state.last_event = $event.type }
            }
            for ($i = 0; $i -lt 200 -and $stderr.Lines.TryDequeue([ref]$line); $i++) { $errors.WriteLine((Protect-Log $line)) }
            $events.Flush()
            $errors.Flush()
            if ($state.last_event -ne $lastPublishedEvent -or $state.thread_id -ne $lastPublishedThread) {
                Write-Json $statePath $state
                $lastPublishedEvent = $state.last_event
                $lastPublishedThread = $state.thread_id
            }
            if ($process.HasExited) {
                if ($stdout.Done.IsCompleted -and $stderr.Done.IsCompleted -and $stdout.Lines.IsEmpty -and $stderr.Lines.IsEmpty) { break }
                if (!$stopAt) { $stopAt = [datetime]::UtcNow }
            }
            if ($stopAt -and ([datetime]::UtcNow - $stopAt).TotalSeconds -ge 3) { break }
            Start-Sleep -Milliseconds 65
        }
        if ($process.HasExited) { $state.exit_code = $process.ExitCode }
    } finally {
        $events.Dispose()
        $errors.Dispose()
    }
    if ($reason -eq 'none' -and $state.exit_code -ne 0) { $reason = 'cli_error' }
    if ($reason -eq 'none') {
        $schema = Read-Json $schemaPath
        if (![IO.File]::Exists($resultPath) -and $req.thread_id -and $agentMessage) {
            try {
                $candidate = ConvertFrom-Json -InputObject $agentMessage
                if (Test-ResultShape $candidate $schema) { Write-Json $resultPath $candidate }
            } catch {}
        }
        if (![IO.File]::Exists($resultPath)) { $reason = 'no_output' }
        else {
            try { $result = Read-Json $resultPath } catch {}
            if (!(Test-ResultShape $result $schema)) { $reason = 'invalid_output' }
        }
    }
} catch {
    if ($reason -eq 'none') { $reason = 'crash' }
    $detail = Protect-Log $_.Exception.Message
    [IO.File]::AppendAllText((Join-Path $JobDir 'stderr.log'), "$detail" + [Environment]::NewLine, $script:Utf8)
} finally {
    if ($tree) { $tree.Dispose() }
    elseif ($process -and $state.codex_pid) {
        try { Stop-JobTree $state.codex_pid $state.codex_started } catch {
            $reason = 'crash'
            [IO.File]::AppendAllText((Join-Path $JobDir 'stderr.log'), (Protect-Log $_.Exception.Message), $script:Utf8)
        }
    }
    if ($process) { $process.Dispose() }
    if ($state -and $state.worker_pid -eq $PID) {
        if ($before) {
            try {
                $after = Get-WorkspaceSnapshot $workdir '' $req.git_exe
                Write-Json (Join-Path $JobDir 'after.json') $after
                Write-Json (Join-Path $JobDir 'changes_report.json') (Get-WorkspaceChanges $before $after)
            } catch {
                if ($reason -eq 'none') { $reason = 'crash' }
                $detail = Protect-Log $_.Exception.Message
                [IO.File]::AppendAllText((Join-Path $JobDir 'stderr.log'), "$detail" + [Environment]::NewLine, $script:Utf8)
            }
        }
        if ($reason -ne 'none') { $result = New-FailedResult $reason (Get-StderrTail $JobDir) }
        Use-DataLock {
            Write-Json (Join-Path $JobDir 'result.json') $result
            if ($state.thread_id) {
                $threadPath = Get-ThreadPath $state.thread_id
                $record = Read-Json $threadPath
                if ($record) {
                    $summary = if ($result.summary.Length -gt 750) { $result.summary.Substring(0, 750) } else { $result.summary }
                    $record.history = @($record.history) + @(@{ job_id = $state.job_id; status = $result.status; summary = (Protect-Log $summary) })
                    Write-Json $threadPath $record
                }
            }
            $state.failure_kind = $reason
            $state.finished_utc = [datetime]::UtcNow.ToString('o')
            $state.state = 'finished'
            Write-Json $statePath $state
        }
    }
}
