# Shared by the installer, scheduled backup and uninstaller.
$configPath = Join-Path $PSScriptRoot 'backup-config.psd1'
if (!(Test-Path -LiteralPath $configPath -PathType Leaf)) {
    throw 'Copy backup-config.template.psd1 to backup-config.psd1 and fill in the machine settings.'
}
$config = Import-PowerShellDataFile -LiteralPath $configPath
if ($config.Repository -notmatch '^sftp:[^<>@/:\s]+@[^<>/\s]+:/.+$' -or
    $config.Repository -match '[<>]') {
    throw 'Set Repository in backup-config.psd1 to sftp:user@host:/path.'
}
if ($config.Tag -notmatch '^[a-zA-Z0-9][a-zA-Z0-9_-]*$') {
    throw 'Set Tag to a machine name using letters, digits, underscores or hyphens.'
}
if ($config.SshKeyFile -notmatch '^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*$' -or $config.SshKeyFile -like '*.pub') {
    throw 'Set SshKeyFile to the private key filename under ~/.ssh, without a path or spaces.'
}
$taskName = "Restic-$($config.Tag)"
$state = Join-Path $env:LOCALAPPDATA "ResticBackup\$($config.Tag)"
