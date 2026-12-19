@echo off
setlocal EnableExtensions
set "PAYLOAD=%TEMP%\PCF-NetworkOptimizer-%RANDOM%-%RANDOM%.ps1"
set "MARKER_LINE="
for /f "tokens=1 delims=:" %%N in ('findstr /n /c:"### POWERSHELL_PAYLOAD ###" "%~f0"') do set "MARKER_LINE=%%N"
if not defined MARKER_LINE (
    echo ERROR: PowerShell payload marker not found.
    exit /b 1
)
more +%MARKER_LINE% "%~f0" > "%PAYLOAD%"
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%PAYLOAD%"
set "RC=%ERRORLEVEL%"
del "%PAYLOAD%" >nul 2>&1
exit /b %RC%
### POWERSHELL_PAYLOAD ###
$ErrorActionPreference = 'Stop'

$AppName = 'PC Facilitado - Network Optimizer (Windows)'
$StateRoot = Join-Path $env:ProgramData 'PCFacilitadoNetworkOptimizer'
$BackupFile = Join-Path $StateRoot 'backup.json'
$ReportDir = Join-Path $env:USERPROFILE 'NetworkOptimizer-Reports'
$null = New-Item -ItemType Directory -Path $StateRoot -Force
$null = New-Item -ItemType Directory -Path $ReportDir -Force
$Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$ReportFile = Join-Path $ReportDir "relatorio-$Stamp.txt"
$null = New-Item -ItemType File -Path $ReportFile -Force

function Write-Log {
    param([string]$Message)
    Write-Host $Message
    Add-Content -LiteralPath $ReportFile -Value $Message
}

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-Administrator)) {
    Write-Host 'Administrator permission is required. Windows will ask for elevation.'
    $argLine = "-NoLogo -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    $elevated = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argLine -Wait -PassThru
    exit $elevated.ExitCode
}

function Get-DefaultGateway {
    try {
        $route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop |
            Sort-Object RouteMetric, InterfaceMetric |
            Select-Object -First 1
        if ($route) { return [string]$route.NextHop }
    } catch { }
    return ''
}

function Test-PingTarget {
    param([string]$Label, [string]$Target)
    if ([string]::IsNullOrWhiteSpace($Target)) { return }
    Write-Log ""
    Write-Log "--- Ping: $Label ($Target), 8 tentativas ---"
    & "$env:SystemRoot\System32\PING.EXE" -n 8 -w 1000 $Target 2>&1 |
        Tee-Object -FilePath $ReportFile -Append | Out-Host
}

function Invoke-Diagnostics {
    param([string]$Phase)
    Write-Log ''
    Write-Log "################ DIAGNOSTICO: $Phase ################"
    Write-Log "Date: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
    Write-Log "Computer: $env:COMPUTERNAME"
    Write-Log ''
    Write-Log '--- Physical network adapters ---'
    try {
        $adapters = Get-NetAdapter -Physical -ErrorAction Stop |
            Sort-Object Status | Select-Object Name, InterfaceDescription, Status, LinkSpeed, MacAddress
        ($adapters | Format-Table -AutoSize | Out-String -Width 220).TrimEnd() | Tee-Object -FilePath $ReportFile -Append | Out-Host
    } catch {
        Write-Log "Could not query adapters: $($_.Exception.Message)"
    }
    Write-Log ''
    Write-Log '--- Default IPv4 route ---'
    $gateway = Get-DefaultGateway
    if ($gateway) { Write-Log "Default gateway: $gateway" } else { Write-Log 'Default gateway not found.' }
    try {
        $routes = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop |
            Select-Object -First 5 DestinationPrefix, NextHop, InterfaceAlias, RouteMetric
        ($routes | Format-Table -AutoSize | Out-String -Width 220).TrimEnd() | Tee-Object -FilePath $ReportFile -Append | Out-Host
    } catch { }
    Write-Log ''
    Write-Log '--- IPv4 DNS servers ---'
    try {
        $dns = Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction Stop |
            Where-Object { $_.ServerAddresses.Count -gt 0 } |
            Select-Object InterfaceAlias, ServerAddresses
        ($dns | Format-List | Out-String -Width 220).TrimEnd() | Tee-Object -FilePath $ReportFile -Append | Out-Host
    } catch { }
    Test-PingTarget 'local gateway' $gateway
    Test-PingTarget 'Cloudflare DNS reference' '1.1.1.1'
    Test-PingTarget 'CS2 server supplied by user' $script:Cs2Target
    Write-Log ''
    Write-Log 'Note: ICMP can be filtered or prioritized differently from the game UDP traffic.'
    Write-Log 'A ping to 1.1.1.1 is not the CS2 server ping.'
}

function Apply-StandardOptimization {
    if (Test-Path -LiteralPath $BackupFile) {
        Write-Log 'A previous backup is pending. No new setting will be changed to avoid overwriting it.'
        Write-Log 'Use menu option 2 to restore before applying another optimization.'
        return
    }

    try {
        $tcp = Get-NetTCPSetting -SettingName Internet -ErrorAction Stop | Select-Object -First 1
        $old = [string]$tcp.AutoTuningLevelLocal
    } catch {
        Write-Log 'The NetTCPIP module is unavailable or the TCP setting could not be read.'
        Write-Log 'No persistent configuration was changed.'
        return
    }

    Write-Log "Current TCP receive-window auto-tuning (Internet profile): $old"
    if ($old -notin @('Disabled', 'HighlyRestricted', 'Restricted')) {
        Write-Log 'No change needed. The setting is already Normal or is a special/managed value.'
        return
    }

    # Save the exact known original value BEFORE making a persistent change.
    $backup = [ordered]@{
        Format = 1
        CreatedAt = (Get-Date).ToString('o')
        TcpChanged = $true
        TcpAutoTuning = $old
    }
    $backupTemp = "$BackupFile.tmp"
    $backup | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $backupTemp -Encoding UTF8
    Move-Item -LiteralPath $backupTemp -Destination $BackupFile -Force
    Write-Log 'Backup saved before changing the TCP setting.'

    & "$env:SystemRoot\System32\netsh.exe" interface tcp set global "autotuninglevel=normal" 2>&1 |
        Tee-Object -FilePath $ReportFile -Append | Out-Host
    if ($LASTEXITCODE -eq 0) {
        Write-Log 'TCP auto-tuning changed to Normal. This mainly affects throughput behavior, not the game UDP ping directly.'
    } else {
        Write-Log "netsh returned exit code $LASTEXITCODE. Backup kept so you can attempt restoration."
    }
}

function Invoke-AdvancedRouteDiagnostics {
    Write-Log ''
    Write-Log '--- Advanced route trace to 1.1.1.1 ---'
    Write-Log 'Windows tracert is built in; no third-party download is required.'
    & "$env:SystemRoot\System32\TRACERT.EXE" -d -h 15 -w 700 '1.1.1.1' 2>&1 |
        Tee-Object -FilePath $ReportFile -Append | Out-Host
    if ($script:Cs2Target) {
        Write-Log ''
        Write-Log "--- Advanced route trace to CS2 target: $script:Cs2Target ---"
        & "$env:SystemRoot\System32\TRACERT.EXE" -d -h 15 -w 700 $script:Cs2Target 2>&1 |
            Tee-Object -FilePath $ReportFile -Append | Out-Host
    }
}

function Restore-Changes {
    if (-not (Test-Path -LiteralPath $BackupFile)) {
        Write-Log 'No pending backup. Nothing to restore.'
        return
    }
    try {
        $backup = Get-Content -LiteralPath $BackupFile -Raw | ConvertFrom-Json
        if ($backup.Format -ne 1) { throw 'Unknown backup format. The backup was not modified.' }
        if ($backup.TcpChanged -eq $true) {
            $old = [string]$backup.TcpAutoTuning
            if ($old -notin @('Disabled', 'HighlyRestricted', 'Restricted')) {
                throw 'The saved TCP value is not one of the expected reversible values.'
            }
            Write-Log "Restoring TCP auto-tuning to original value: $old"
            & "$env:SystemRoot\System32\netsh.exe" interface tcp set global "autotuninglevel=$($old.ToLowerInvariant())" 2>&1 |
                Tee-Object -FilePath $ReportFile -Append | Out-Host
            if ($LASTEXITCODE -ne 0) { throw "netsh failed with exit code $LASTEXITCODE" }
        }
        Remove-Item -LiteralPath $BackupFile -Force
        Write-Log 'Restoration completed. Backup removed after successful restore.'
    } catch {
        Write-Log "RESTORE ERROR: $($_.Exception.Message)"
        Write-Log 'Backup retained. Do not delete it; resolve the issue and retry option 2.'
    }
}

Write-Host ''
Write-Host '=============================================================='
Write-Host " $AppName"
Write-Host '=============================================================='
Write-Host "Report: $ReportFile"
Write-Host "Backup/restore: $BackupFile"
Write-Host 'This tool measures your route and applies only limited reversible settings.'
Write-Host 'It does not promise a lower ping.'

$script:Cs2Target = ''
while ($true) {
    Write-Host ''
    Write-Host 'MENU'
    Write-Host '  0 - Standard optimization (safe TCP check + measurements)'
    Write-Host '  1 - Advanced optimization (standard + detailed route traces)'
    Write-Host '  2 - Restore previous settings'
    Write-Host '  3 - Exit'
    $choice = Read-Host 'Choose'
    switch ($choice) {
        { $_ -in '0', '1' } {
            $targetInput = Read-Host 'CS2 server IP or hostname (Enter to skip)'
            if ($targetInput -match '^[A-Za-z0-9][A-Za-z0-9.-]{0,252}$') {
                $script:Cs2Target = $targetInput
            } else {
                $script:Cs2Target = ''
                if ($targetInput) { Write-Host 'Invalid host format; CS2-specific test skipped.' }
            }
            Invoke-Diagnostics 'BEFORE OPTIMIZATION'
            Apply-StandardOptimization
            Invoke-Diagnostics 'AFTER OPTIMIZATION'
            if ($choice -eq '1') { Invoke-AdvancedRouteDiagnostics }
            Write-Log "Report saved: $ReportFile"
            Write-Host 'Press Enter to return to the menu.'
            [void](Read-Host)
        }
        '2' {
            Restore-Changes
            Write-Host 'Press Enter to return to the menu.'
            [void](Read-Host)
        }
        '3' {
            Write-Host "Report: $ReportFile"
            break
        }
        default { Write-Host 'Invalid option.' }
    }
    if ($choice -eq '3') { break }
}
