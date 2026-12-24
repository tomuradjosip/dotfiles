#requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Backup', 'Init', 'Snapshots', 'Check', 'Status', 'Restore', 'PreviewRetention')]
    [string]$Mode = 'Backup',
    [string]$RestoreTo,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
if ($Force -and $Mode -ne 'Backup') {
    throw '-Force only applies to backups. Run .\backup.ps1 -Force to skip the interval check.'
}
. "$PSScriptRoot\settings.ps1"
$marker = Join-Path $state 'last-success'
$lockPath = Join-Path $state 'backup.lock'
$log = Join-Path $state 'backup.log'
$passwordFile = Join-Path $state 'password.xml'

function Invoke-Restic {
    $sshOptions = "-F none -i ~/.ssh/$($config.SshKeyFile) -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=15"
    $previous = $env:RESTIC_PASSWORD
    try {
        $secret = Import-Clixml -LiteralPath $passwordFile
        $env:RESTIC_PASSWORD = [System.Net.NetworkCredential]::new('', $secret).Password
        # Windows PowerShell wraps native stderr in ErrorRecords. Use the actual
        # Restic exit code, including code 3 for an incomplete backup.
        $ErrorActionPreference = 'Continue'
        $global:LASTEXITCODE = -1
        & $restic -r $config.Repository -o "sftp.args=$sshOptions" @args 2>&1 |
            ForEach-Object { "$_" }
        if ($LASTEXITCODE -ne 0) {
            throw "restic $($args[0]) failed with exit code $LASTEXITCODE"
        }
    } finally {
        $env:RESTIC_PASSWORD = $previous
    }
}

function Get-BackupPaths {
    foreach ($entry in $config.Paths) {
        $path = switch ($entry) {
            'Documents' { [Environment]::GetFolderPath('MyDocuments') }
            'Desktop'   { [Environment]::GetFolderPath('DesktopDirectory') }
            'Pictures'  { [Environment]::GetFolderPath('MyPictures') }
            default     { [Environment]::ExpandEnvironmentVariables($entry) }
        }
        if (!$path -or ![IO.Path]::IsPathRooted($path) -or
            !(Test-Path -LiteralPath $path -PathType Container)) {
            throw "Missing or invalid backup folder: $entry"
        }
        $path
    }
}

function Get-LastSuccess {
    if (Test-Path -LiteralPath $marker) { (Get-Item -LiteralPath $marker).LastWriteTimeUtc }
}

if ($Mode -eq 'Status') {
    $last = Get-LastSuccess
    $running = (Test-Path -LiteralPath $lockPath) -or (Get-ScheduledTask -TaskName $taskName).State -eq 'Running'
    if ($running) { 'Backup in progress. Wait for it to finish before starting another run.' }
    Get-ScheduledTaskInfo -TaskName $taskName |
        Select-Object LastRunTime, LastTaskResult, NextRunTime
    if ($last) { "Last successful backup: $($last.ToLocalTime())" }
    elseif (!$running) { Write-Warning 'No successful backup recorded yet.' }
    if ($last -and $last -lt [datetime]::UtcNow.AddDays(-7)) {
        Write-Warning 'No successful backup recorded in the past seven days.'
    }
    if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 10 }
    return
}

$restic = (Get-Command restic.exe -CommandType Application).Source
# Keep the same history when the list of source folders changes.
$groupOptions = @('--tag', $config.Tag, '--group-by', 'host,tags')
$retentionOptions = @(
    '--keep-daily', $config.KeepDaily
    '--keep-weekly', $config.KeepWeekly
    '--keep-monthly', $config.KeepMonthly
)
switch ($Mode) {
    'Init'      { Invoke-Restic init; return }
    'Snapshots' { Invoke-Restic snapshots --tag $config.Tag; return }
    'Check'     { Invoke-Restic check; return }
    'PreviewRetention' { Invoke-Restic forget @groupOptions @retentionOptions --dry-run; return }
    'Restore' {
        if (!$RestoreTo -or ![IO.Path]::IsPathRooted($RestoreTo) -or (Test-Path -LiteralPath $RestoreTo)) {
            throw 'Supply -RestoreTo with a new, absolute directory path.'
        }
        Invoke-Restic restore latest --tag $config.Tag --target $RestoreTo
        return
    }
}

# Task Scheduler's IgnoreNew setting doesn't cover manual PowerShell runs.
# The open handle owns the lock, so a leftover file cannot block a new run.
try {
    $lock = [IO.FileStream]::new($lockPath, [IO.FileMode]::OpenOrCreate,
        [IO.FileAccess]::Write, [IO.FileShare]::None, 4096, [IO.FileOptions]::DeleteOnClose)
} catch [IO.IOException] {
    $code = $_.Exception.GetBaseException().HResult -band 0xffff
    # Windows sharing/lock violation or Unix EWOULDBLOCK.
    if ($code -notin 32, 33, 11, 35) { throw }
    'Backup already running. Use .\backup.ps1 -Mode Status to check progress.'
    return
}

try {
    $last = Get-LastSuccess
    if (!$Force -and $last -and [datetime]::UtcNow -lt $last.AddHours($config.IntervalHours)) {
        $next = $last.AddHours($config.IntervalHours).ToLocalTime()
        "Backup skipped. Next eligible at $next. Run .\backup.ps1 -Force to back up now."
        return
    }
    if ((Test-Path -LiteralPath $log) -and (Get-Item -LiteralPath $log).Length -gt 1MB) {
        Move-Item -LiteralPath $log -Destination "$log.1" -Force
    }
    "$(Get-Date -Format o) Starting backup" | Out-File -LiteralPath $log -Append -Encoding utf8
    $paths = @(Get-BackupPaths)
    if (!$paths.Count) { throw 'No backup folders configured.' }
    $options = foreach ($pattern in $config.Excludes) { '--iexclude'; $pattern }
    Invoke-Restic backup @groupOptions @options -- @paths |
        Out-File -LiteralPath $log -Append -Encoding utf8
    Invoke-Restic forget @groupOptions @retentionOptions --prune |
        Out-File -LiteralPath $log -Append -Encoding utf8
    Set-Content -LiteralPath $marker -Value ([datetime]::UtcNow.ToString('o'))
    "$(Get-Date -Format o) Finished" | Out-File -LiteralPath $log -Append -Encoding utf8
    "Backup completed. See $log for details."
} catch {
    $failure = $_
    try {
        "$(Get-Date -Format o) ERROR: $failure" | Out-File -LiteralPath $log -Append -Encoding utf8
    } catch {
        Write-Warning "Could not write to $log."
    }
    throw $failure
} finally {
    $lock.Dispose()
}
