@{
    # Copy to backup-config.psd1 and replace the placeholders on each machine.
    # Use the SFTP path visible to the backup account. Keep passwords out of this file.
    Repository = 'sftp:<user>@<host>:/repo'
    Tag = '<machine-name>'  # Also names the scheduled task and local state folder.
    SshKeyFile = 'id_ed25519_restic'  # Private key filename under ~/.ssh

    IntervalHours = 24
    KeepDaily = 7
    KeepWeekly = 4
    KeepMonthly = 6

    # Windows known folders follow redirection, including OneDrive.
    # You can also add paths such as 'D:\Projects' or '%USERPROFILE%\Music'.
    Paths = @(
        'Documents'
        'Desktop'
        'Pictures'
    )
    Excludes = @('Thumbs.db', 'desktop.ini', '~$*', '*.tmp')
}
