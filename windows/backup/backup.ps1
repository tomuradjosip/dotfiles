#requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Backup', 'Init', 'Snapshots', 'Check', 'Status', 'Restore')]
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

$last = if (Test-Path -LiteralPath $marker) { (Get-Item -LiteralPath $marker).LastWriteTimeUtc }
if ($Mode -eq 'Status') {
    Get-ScheduledTaskInfo -TaskName $taskName |
        Select-Object LastRunTime, LastTaskResult, NextRunTime
    if ($last) { "Last successful backup: $($last.ToLocalTime())" }
    if (!$last -or $last -lt [datetime]::UtcNow.AddDays(-7)) {
        Write-Warning 'No successful backup recorded in the past seven days.'
    }
    if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 10 }
    return
}

$restic = (Get-Command restic.exe -CommandType Application).Source
switch ($Mode) {
    'Init'      { Invoke-Restic init; return }
    'Snapshots' { Invoke-Restic snapshots --tag $config.Tag; return }
    'Check'     { Invoke-Restic check; return }
    'Restore' {
        if (!$RestoreTo -or ![IO.Path]::IsPathRooted($RestoreTo) -or (Test-Path -LiteralPath $RestoreTo)) {
            throw 'Supply -RestoreTo with a new, absolute directory path.'
        }
        Invoke-Restic restore latest --tag $config.Tag --target $RestoreTo
        return
    }
}

if (!$Force -and $last -and [datetime]::UtcNow -lt $last.AddHours($config.IntervalHours)) {
    $next = $last.AddHours($config.IntervalHours).ToLocalTime()
    "Backup skipped. Next eligible at $next. Run .\backup.ps1 -Force to back up now."
    return
}
if ((Test-Path -LiteralPath $log) -and (Get-Item -LiteralPath $log).Length -gt 1MB) {
    Move-Item -LiteralPath $log -Destination "$log.1" -Force
}

try {
    "$(Get-Date -Format o) Starting backup" | Out-File -LiteralPath $log -Append -Encoding utf8
    $paths = @(Get-BackupPaths)
    if (!$paths.Count) { throw 'No backup folders configured.' }
    $options = foreach ($pattern in $config.Excludes) { '--iexclude'; $pattern }
    Invoke-Restic backup --tag $config.Tag @options -- @paths |
        Out-File -LiteralPath $log -Append -Encoding utf8
    Invoke-Restic forget --tag $config.Tag --keep-daily $config.KeepDaily `
        --keep-weekly $config.KeepWeekly --keep-monthly $config.KeepMonthly --prune |
        Out-File -LiteralPath $log -Append -Encoding utf8
    Set-Content -LiteralPath $marker -Value ([datetime]::UtcNow.ToString('o'))
    "$(Get-Date -Format o) Finished" | Out-File -LiteralPath $log -Append -Encoding utf8
    "Backup completed. See $log for details."
} catch {
    "$(Get-Date -Format o) ERROR: $_" | Out-File -LiteralPath $log -Append -Encoding utf8
    throw
}
