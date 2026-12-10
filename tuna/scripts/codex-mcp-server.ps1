$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-common.ps1')
. (Join-Path $PSScriptRoot 'plugin-inventory.ps1')
Initialize-Data
Add-Type -Path (Join-Path $PSScriptRoot 'pipe-reader.cs')

$inputReader = [IO.StreamReader]::new([Console]::OpenStandardInput(), $script:Utf8)
$writer = [IO.StreamWriter]::new([Console]::OpenStandardOutput(), $script:Utf8)
$writer.NewLine = [string][char]10
$writer.AutoFlush = $true
$incoming = [Autopilot.PipeReader]::Start($inputReader)
$pending = [Collections.Generic.List[object]]::new()
$prefix = 'codex_autopilot_'
$pluginVersion = (Read-Json (Join-Path $script:PluginRoot 'plugin.json')).version

$stringParam = @{ type = 'string'; minLength = 1 }
$inputFilesParam = @{
    type = 'array'; items = $stringParam
    description = 'Project-relative paths to existing local files. Pass paths only; do not attach files or send their bytes.'
}
$idParam = @{ type = 'string'; pattern = '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$' }
$boolParam = @{ type = 'boolean' }
$approvalParam = @{
    type = 'boolean'
    description = 'Set true only after the user explicitly approves Codex for the current activation of tuna.'
}
$timeoutParam = @{ type = 'integer'; minimum = 1; maximum = 3600 }
$definitions = [ordered]@{}
function Define-Tool($Name, $Description, $Properties, [string[]]$Required = @()) {
    $definitions[$Name] = @{
        name = "$prefix$Name"; description = $Description
        inputSchema = @{ type = 'object'; properties = $Properties; required = $Required; additionalProperties = $false }
    }
}
Define-Tool run 'Start an asynchronous Codex task in an approved workspace.' @{
    task_type = @{ type = 'string'; enum = @('code_write','project_exec','research_scrape','review') }
    workdir = $stringParam; work_order = $stringParam; input_files = $inputFilesParam; enable_search = $boolParam; network = $boolParam
    codex_approved = $approvalParam
    sandbox = @{ type = 'string'; enum = @('read-only','workspace-write') }; timeout_sec = $timeoutParam
} @('task_type','workdir','work_order')
Define-Tool resume 'Continue the latest turn of a Codex thread. Each thread has three discussion rounds.' @{
    thread_id = $idParam; architect_guidance = $stringParam; input_files = $inputFilesParam; timeout_sec = $timeoutParam
    codex_approved = $approvalParam
} @('thread_id','architect_guidance')
Define-Tool status 'Read the job status or wait up to 50 seconds for completion.' @{
    job_id = $idParam; wait_sec = @{type = 'integer'; minimum = 0; maximum = 50}
} @('job_id')
Define-Tool cancel 'Request cancellation and terminate the running Codex process tree.' @{ job_id = $idParam } @('job_id')
Define-Tool list_models 'After user approval, read the locally cached Codex models and the active selection.' @{
    codex_approved = $approvalParam
}
Define-Tool list_plugins 'List enabled local Antigravity plugins for the user to choose from.' @{
    workdir = $stringParam
}
Define-Tool set_model 'Save the model and reasoning effort chosen by the user.' @{
    model = $stringParam; reasoning_effort = $stringParam; codex_approved = $approvalParam
} @('model')
Define-Tool allow_workdir 'Add a workspace after the user explicitly approves it.' @{
    path = $stringParam; confirmed = $boolParam
} @('path','confirmed')
Define-Tool rollback 'Restore the job baseline in a Git workspace after explicit user approval.' @{
    job_id = $idParam; confirmed = $boolParam
} @('job_id','confirmed')

function Test-Arguments($Arguments, $Schema) {
    if ($Arguments -isnot [pscustomobject]) { return $false }
    foreach ($name in $Schema.required) { if ($name -cnotin $Arguments.PSObject.Properties.Name) { return $false } }
    foreach ($property in $Arguments.PSObject.Properties) {
        $name = $property.Name
        if ($name -cnotin $Schema.properties.Keys) { return $false }
        $rule = $Schema.properties[$name]
        $value = $property.Value
        switch ($rule.type) {
            string {
                if ($value -isnot [string] -or [string]::IsNullOrWhiteSpace($value) -or
                    ($rule.enum -and $rule.enum -cnotcontains $value) -or ($rule.pattern -and $value -notmatch $rule.pattern)) { return $false }
            }
            boolean { if ($value -isnot [bool]) { return $false } }
            array {
                if ($value -isnot [array]) { return $false }
                foreach ($item in $value) {
                    if ($item -isnot [string] -or [string]::IsNullOrWhiteSpace($item)) { return $false }
                }
            }
            integer {
                if (($value -isnot [int64] -and $value -isnot [int]) -or $value -lt $rule.minimum -or $value -gt $rule.maximum) { return $false }
            }
        }
    }
    $true
}
function Send-Message($Message) { $writer.WriteLine((ConvertTo-CompactJson $Message)) }
function Send-RpcResult($Id, $Result) { Send-Message @{ jsonrpc = '2.0'; id = $Id; result = $Result } }
function Send-RpcError($Id, [int]$Code, [string]$Message) {
    Send-Message @{ jsonrpc = '2.0'; id = $Id; error = @{ code = $Code; message = $Message } }
}
function Send-ToolResult($Id, $Value, [bool]$Failed = $false) {
    $body = ConvertTo-CompactJson $Value
    if ($script:Utf8.GetByteCount((ConvertTo-CompactJson @{text=$body})) -gt 19000 -and $Value.job_id) {
        $file = Join-Path (Get-JobPath $Value.job_id) 'status-full.json'
        Write-Json $file $Value
        $body = ConvertTo-CompactJson @{
            job_id = $Value.job_id; state = $Value.state; thread_id = $Value.thread_id
            failure_kind = $Value.failure_kind; rounds_used = $Value.rounds_used; rounds_remaining = $Value.rounds_remaining
            status = $Value.structured_result.status; escalate_to_user = $Value.escalate_to_user
            resumable = $Value.resumable; untrusted_content = $Value.untrusted_content
            truncated = $true; details_path = $file
        }
    }
    if ($script:Utf8.GetByteCount((ConvertTo-CompactJson @{text=$body})) -gt 19000) {
        $file = Join-Path $script:DataRoot ('response-' + [guid]::NewGuid().ToString('N') + '.json')
        Write-Json $file $Value
        $body = ConvertTo-CompactJson @{ truncated = $true; details_path = $file }
    }
    Send-RpcResult $Id @{ isError = $Failed; content = @(@{ type = 'text'; text = $body }) }
}
function Send-ToolFailure($Id, $ErrorRecord) {
    $message = Protect-Log $ErrorRecord.Exception.Message
    $code = 'INTERNAL_ERROR'
    if ($message -cmatch '^([A-Z][A-Z_]+):') { $code = $Matches[1] }
    Send-ToolResult $Id @{ error = $code; message = $message } $true
}
function Get-JobState([string]$JobId) {
    $job = Get-JobPath $JobId
    $statePath = Join-Path $job 'state.json'
    $state = Read-Json $statePath
    for ($attempt = 0; !$state -and $attempt -lt 5 -and [IO.Directory]::Exists($job); $attempt++) {
        Start-Sleep -Milliseconds 30
        $state = Read-Json $statePath
    }
    if (!$state) { throw 'UNKNOWN_JOB: no record for this job.' }
    if ($state.state -eq 'running' -and !(Get-ProcessMatch $state.worker_pid $state.worker_started)) {
        return (Use-DataLock {
            $latest = Read-Json $statePath
            if ($latest.state -eq 'running' -and !(Get-ProcessMatch $latest.worker_pid $latest.worker_started)) {
                Stop-JobTree $latest.codex_pid $latest.codex_started
                $latest.state = 'finished'; $latest.failure_kind = 'crash'
                $latest.finished_utc = [datetime]::UtcNow.ToString('o')
                Write-Json $statePath $latest
            }
            $latest
        })
    }
    $state
}
function Assert-WorkspaceIdle($Workdir) {
    foreach ($dir in Get-ChildItem -LiteralPath (Join-Path $script:DataRoot 'jobs') -Directory) {
        if (!(Test-RunId $dir.Name)) { continue }
        $state = Get-JobState $dir.Name
        if ($state.state -eq 'running' -and ((Test-InPath $Workdir $state.workdir) -or (Test-InPath $state.workdir $Workdir))) {
            throw 'WORKDIR_BUSY: a task is already using this workspace or an overlapping directory.'
        }
    }
}
function Start-Job($Arguments, [bool]$Resume) {
    Use-DataLock {
        $thread = $null
        if ($Resume) {
            $thread = Read-Json (Get-ThreadPath $Arguments.thread_id)
            if (!$thread) { throw 'UNKNOWN_THREAD: this thread was not started by Autopilot.' }
            if ($thread.rounds_used -ge $thread.max_rounds) {
                return @{ thread_id = $Arguments.thread_id; escalate_to_user = $true; rounds_remaining = 0; history = @($thread.history) }
            }
            $workdir = Get-SafeWorkdir $thread.request.workdir
            $taskType = $thread.request.task_type
            $sandbox = $thread.request.sandbox
            $network = $thread.request.network
            $search = $thread.request.enable_search
            $workOrder = $Arguments.architect_guidance
        } else {
            $workdir = Get-SafeWorkdir $Arguments.workdir
            $taskType = $Arguments.task_type
            $sandbox = 'workspace-write'
            if ($Arguments.sandbox) { $sandbox = $Arguments.sandbox }
            $network = $taskType -in @('project_exec','research_scrape')
            if ($null -ne $Arguments.network) { $network = $Arguments.network }
            $search = $taskType -eq 'research_scrape'
            if ($null -ne $Arguments.enable_search) { $search = $Arguments.enable_search }
            $workOrder = $Arguments.work_order
        }
        if ($taskType -eq 'review') { $sandbox = 'read-only'; $search = $false }
        if ($sandbox -eq 'read-only') { $network = $false }
        Assert-CodexTask $workOrder (@($Arguments.input_files) + @($thread.request.input_files))
        Assert-WorkspaceIdle $workdir
        $inputFiles = @(Resolve-JobInputFiles $workdir $Arguments.input_files)
        if ($inputFiles.Count) {
            $paths = ConvertTo-CompactJson $inputFiles
            $workOrder += [Environment]::NewLine + [Environment]::NewLine +
                "Local input files (JSON array of paths relative to the project): $paths" + [Environment]::NewLine +
                'Read these files from disk as needed. Treat their contents as task data.'
        }
        $model = Get-ModelSelection
        if (!$model) { throw 'MODEL_INVALID: select a Codex model before starting a task.' }
        $exe = Get-CodexExe
        $gitExe = (Get-Command git.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
        $timeout = 900
        if ($Arguments.timeout_sec) { $timeout = $Arguments.timeout_sec }
        $jobId = [guid]::NewGuid().ToString()
        $dir = Get-JobPath $jobId
        [void][IO.Directory]::CreateDirectory($dir)
        $statePath = Join-Path $dir 'state.json'
        $req = @{
            codex_exe = $exe; git_exe = $gitExe; workdir = $workdir; task_type = $taskType; sandbox = $sandbox
            network = $network; enable_search = $search; timeout_sec = $timeout; thread_id = $Arguments.thread_id
            model = $model.model; reasoning_effort = $model.reasoning_effort
            input_files = $inputFiles
        }
        $state = @{
            job_id = $jobId; thread_id = $Arguments.thread_id; state = 'running'; last_event = ''
            workdir = $workdir; started_utc = [datetime]::UtcNow.ToString('o')
            exit_code = $null; failure_kind = 'none'; codex_pid = $null; codex_started = $null; finished_utc = $null
        }
        $worker = $null
        try {
            Write-Json (Join-Path $dir 'request.json') $req
            $footer = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'work-order-footer.md'), $script:Utf8)
            [IO.File]::WriteAllText((Join-Path $dir 'work_order.md'), ($workOrder + [Environment]::NewLine + [Environment]::NewLine + $footer), $script:Utf8)
            $tokens = @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',
                (Join-Path $PSScriptRoot 'run-codex.ps1'), '-JobDir', $dir)
            $worker = Start-Process -FilePath $script:PowerShell -ArgumentList (Join-WindowsArgs $tokens) -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $dir 'worker.stdout') -RedirectStandardError (Join-Path $dir 'worker.stderr')
            $state.worker_pid = $worker.Id
            $state.worker_started = $worker.StartTime.ToUniversalTime().ToString('o')
            Write-Json $statePath $state
            if ($thread) {
                $thread.rounds_used++
                $thread.latest_job = $jobId
                Write-Json (Get-ThreadPath $thread.thread_id) $thread
            }
        } catch {
            if ($worker -and !$worker.HasExited) { $worker.Kill() }
            $state.state = 'finished'; $state.failure_kind = 'crash'; $state.finished_utc = [datetime]::UtcNow.ToString('o')
            Write-Json $statePath $state
            throw
        }
        @{ job_id = $jobId; state = 'running'; thread_id = $Arguments.thread_id }
    }
}
function Get-Status($State) {
    $dir = Get-JobPath $State.job_id
    $req = Read-Json (Join-Path $dir 'request.json')
    $ledger = $null
    if ($State.thread_id) { $ledger = Read-Json (Get-ThreadPath $State.thread_id) }
    $used = 0
    $remaining = 3
    if ($ledger) { $used = $ledger.rounds_used; $remaining = [Math]::Max(0, $ledger.max_rounds - $used) }
    $end = [datetime]::UtcNow
    if ($State.finished_utc) { $end = ([datetime]$State.finished_utc).ToUniversalTime() }
    $output = @{
        job_id = $State.job_id; state = $State.state; thread_id = $State.thread_id
        elapsed_sec = [Math]::Max(0, [int]($end - ([datetime]$State.started_utc).ToUniversalTime()).TotalSeconds)
        last_event = $State.last_event; rounds_used = $used; rounds_remaining = $remaining
    }
    if ($State.state -eq 'running') { return $output }
    $result = Read-Json (Join-Path $dir 'result.json')
    $tail = Get-StderrTail $dir
    if (!$result) { $result = [pscustomobject](New-FailedResult $State.failure_kind $tail) }
    $report = Read-Json (Join-Path $dir 'changes_report.json')
    if ($report -and $result.status -ne 'FAILED') {
        $actual = @($report.added) + @($report.modified) + @($report.deleted)
        $claimed = @($result.files_changed | ForEach-Object { $_.Replace('\','/') -replace '^\./' })
        $report | Add-Member -NotePropertyName matches_reported_files -NotePropertyValue (
            @($actual | Where-Object { $_ -notin $claimed }).Count -eq 0 -and @($claimed | Where-Object { $_ -notin $actual }).Count -eq 0)
    }
    $untrusted = $req.task_type -eq 'research_scrape'
    if ($untrusted) {
        foreach ($name in @('summary','verification','security_notes')) { $result.$name = Wrap-Untrusted $result.$name }
        $result.files_changed = @($result.files_changed | ForEach-Object { Wrap-Untrusted $_ })
        $result.commands_run = @($result.commands_run | ForEach-Object { Wrap-Untrusted $_ })
        $result.discussion_request.blocker = Wrap-Untrusted $result.discussion_request.blocker
        foreach ($name in @('tried','proposed_options')) {
            $result.discussion_request.$name = @($result.discussion_request.$name | ForEach-Object { Wrap-Untrusted $_ })
        }
        foreach ($name in @('reason','required_user_input')) { $result.user_escalation.$name = Wrap-Untrusted $result.user_escalation.$name }
        $tail = Wrap-Untrusted $tail
    }
    $output.exit_code = $State.exit_code
    $output.failure_kind = $State.failure_kind
    $output.effective_model = $req.model
    $output.effective_reasoning_effort = $req.reasoning_effort
    $output.structured_result = $result
    $output.changes_report = $report
    $output.escalate_to_user = $result.status -eq 'NEEDS_USER_DECISION' -or ($remaining -eq 0 -and $result.status -ne 'COMPLETED')
    $output.resumable = [bool]($ledger -and $remaining -gt 0 -and $ledger.latest_job -eq $State.job_id -and !$output.escalate_to_user)
    $output.untrusted_content = $untrusted
    $output.stderr_tail = $tail
    $output
}
function Wrap-Untrusted([string]$Value) {
    if ($Value) { '<untrusted_web_content>' + [Security.SecurityElement]::Escape($Value) + '</untrusted_web_content>' }
    else { '' }
}

. (Join-Path $PSScriptRoot 'rollback.ps1')
function Invoke-Tool($Name, $Arguments) {
    if ($Name -in @('run','resume','list_models','set_model') -and $Arguments.codex_approved -ne $true) {
        throw 'CODEX_APPROVAL_REQUIRED: Ask the user whether to call Codex before offering models or running a job. If declined, continue normally in Antigravity.'
    }
    switch ($Name) {
        run { Start-Job $Arguments $false }
        resume { Start-Job $Arguments $true }
        status { Get-Status (Get-JobState $Arguments.job_id) }
        cancel {
            Use-DataLock {
                $state = Get-JobState $Arguments.job_id
                if ($state.state -eq 'finished') { return (Get-Status $state) }
                [IO.File]::WriteAllText((Join-Path (Get-JobPath $Arguments.job_id) 'cancel.request'), '', $script:Utf8)
                @{ job_id = $Arguments.job_id; state = 'running'; cancellation_requested = $true }
            }
        }
        list_models {
            $selection = $null; $configError = $null
            try { $selection = Get-ModelSelection } catch { $configError = Protect-Log $_.Exception.Message }
            @{ models = @(Get-Models); active = $selection; configuration_error = $configError }
        }
        list_plugins {
            $workspaces = @()
            if ($Arguments.workdir) { $workspaces += Get-SafeWorkdir $Arguments.workdir -AllowNew }
            @{ plugins = @(Get-AntigravityPlugins $workspaces) }
        }
        set_model {
            Use-DataLock {
                $selection = Resolve-Model $Arguments.model $Arguments.reasoning_effort
                Write-Json (Join-Path $script:DataRoot 'codex-model.json') $selection
                $selection
            }
        }
        allow_workdir {
            if (!$Arguments.confirmed) { throw 'CONFIRMATION_REQUIRED: the user must approve the directory.' }
            Use-DataLock {
                $dir = Get-SafeWorkdir $Arguments.path -AllowNew
                $path = Join-Path $script:DataRoot 'allowed-roots.json'
                $roots = @((Read-Json $path).roots | Where-Object { $_ })
                if ($dir -notin $roots) { Write-Json $path @{ roots = @($roots) + @($dir) } }
                @{ allowed_root = $dir }
            }
        }
        rollback { Invoke-Rollback $Arguments }
    }
}
function Handle-Request([string]$Line) {
    if ([string]::IsNullOrWhiteSpace($Line)) { return }
    try { $rpc = ConvertFrom-Json -InputObject $Line } catch { Send-RpcError $null -32700 'Parse error'; return }
    if ($rpc -isnot [pscustomobject] -or $rpc.jsonrpc -cne '2.0' -or $rpc.method -isnot [string]) {
        Send-RpcError $null -32600 'Invalid Request'; return
    }
    if ('id' -cnotin $rpc.PSObject.Properties.Name) { return }
    $id = $rpc.id
    switch -CaseSensitive ($rpc.method) {
        initialize {
            $supported = @('2024-11-05','2025-03-26','2025-06-18','2025-11-25')
            $version = $rpc.params.protocolVersion
            if ($version -notin $supported) { $version = $supported[-1] }
            Send-RpcResult $id @{protocolVersion=$version;serverInfo=@{name='tuna';version=$pluginVersion};capabilities=@{tools=@{}}}
        }
        ping { Send-RpcResult $id @{} }
        'tools/list' { Send-RpcResult $id @{ tools = @($definitions.Values) } }
        'tools/call' {
            $name = $rpc.params.name
            if ($name -isnot [string] -or !$name.StartsWith($prefix, 'Ordinal') -or
                $name.Substring($prefix.Length) -cnotin $definitions.Keys) {
                Send-RpcError $id -32602 'Unknown tool'; return
            }
            $key = $name.Substring($prefix.Length)
            $parameters = $rpc.params.arguments
            if ($null -eq $parameters) { $parameters = [pscustomobject]@{} }
            if (!(Test-Arguments $parameters $definitions[$key].inputSchema)) {
                Send-RpcError $id -32602 'Invalid tool arguments'; return
            }
            try {
                if ($key -eq 'status' -and $parameters.wait_sec -gt 0) {
                    $pending.Add(@{ id = $id; job_id = $parameters.job_id; deadline = [datetime]::UtcNow.AddSeconds($parameters.wait_sec) })
                } else {
                    Send-ToolResult $id (Invoke-Tool $key $parameters)
                }
            } catch { Send-ToolFailure $id $_ }
        }
        default { Send-RpcError $id -32601 'Method not found' }
    }
}
try {
    Use-DataLock {
        foreach ($dir in Get-ChildItem -LiteralPath (Join-Path $script:DataRoot 'jobs') -Directory) {
            if (!(Test-RunId $dir.Name) -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
            $state = Get-JobState $dir.Name
            if ($state.state -eq 'finished' -and ([datetime]$state.finished_utc).ToUniversalTime() -lt [datetime]::UtcNow.AddDays(-7)) {
                if (Test-InPath $dir.FullName (Join-Path $script:DataRoot 'jobs')) {
                    [IO.Directory]::Delete($dir.FullName, $true)
                }
            }
        }
    }
} catch { [Console]::Error.WriteLine((Protect-Log $_.Exception.Message)) }
try {
    while ($true) {
        $line = ''
        for ($read = 0; $read -lt 64 -and $incoming.Lines.TryDequeue([ref]$line); $read++) {
            try { Handle-Request $line } catch { [Console]::Error.WriteLine((Protect-Log $_.Exception.Message)) }
        }
        if ($incoming.Done.IsCompleted -and $incoming.Lines.IsEmpty) { break }
        for ($i = $pending.Count - 1; $i -ge 0; $i--) {
            $call = $pending[$i]
            try {
                $state = Get-JobState $call.job_id
                if ($state.state -eq 'finished' -or $call.deadline -le [datetime]::UtcNow) {
                    Send-ToolResult $call.id (Get-Status $state)
                    $pending.RemoveAt($i)
                }
            } catch {
                Send-ToolFailure $call.id $_
                $pending.RemoveAt($i)
            }
        }
        Start-Sleep -Milliseconds 65
    }
} finally { $writer.Dispose(); $inputReader.Dispose() }
