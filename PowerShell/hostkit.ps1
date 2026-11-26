# HostKit for Windows.
# Compatible with Windows PowerShell 5.1 and PowerShell 7.
# Keep this source file ASCII-only to avoid encoding problems.

$AppName = 'HostKit'
$AppVersion = '1.1'
$MachineName = [Environment]::MachineName
$CurrentUser = [Environment]::UserName

function Show-Heading {
    param(
        [string]$Text
    )

    Write-Host ''
    Write-Host ('=== {0} ===' -f $Text) -ForegroundColor Cyan
    Write-Host ''
}

function Wait-Menu {
    Write-Host ''
    [void](Read-Host 'Press Enter to return to the menu')
}

function Test-CommandAvailable {
    param(
        [string]$Name
    )

    return ($null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue))
}

function Read-TargetAddress {
    $Address = Read-Host 'Enter a hostname or IP address without a URL or path'

    if ([string]::IsNullOrWhiteSpace($Address)) {
        throw 'The address cannot be empty.'
    }

    $Address = $Address.Trim()

    if ($Address.StartsWith('-') -or $Address -match '[\s/\\]') {
        throw 'Invalid address. Enter only a hostname or IP address.'
    }

    return $Address
}

function Show-SystemInfo {
    Show-Heading 'System information'

    Write-Host ('Computer:     {0}' -f $MachineName)
    Write-Host ('User:         {0}' -f $CurrentUser)
    Write-Host ('PowerShell:   {0}' -f $PSVersionTable.PSVersion)
    Write-Host ('OS version:   {0}' -f [Environment]::OSVersion.VersionString)
    Write-Host ('64-bit OS:    {0}' -f [Environment]::Is64BitOperatingSystem)
    Write-Host ('Logical CPUs: {0}' -f [Environment]::ProcessorCount)

    $OS = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop

    $CPU = Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop |
        Select-Object -First 1

    Write-Host ('OS name:      {0}' -f $OS.Caption)
    Write-Host ('CPU:          {0}' -f $CPU.Name)
    Write-Host ('Total RAM:    {0:N2} GB' -f ($OS.TotalVisibleMemorySize / 1MB))
    Write-Host ('Free RAM:     {0:N2} GB' -f ($OS.FreePhysicalMemory / 1MB))
    Write-Host ('Last boot:    {0}' -f $OS.LastBootUpTime)

    if ($null -ne $OS.LastBootUpTime) {
        $Uptime = (Get-Date) - $OS.LastBootUpTime

        Write-Host ('Uptime:       {0} days, {1} hours, {2} minutes' -f
            $Uptime.Days, $Uptime.Hours, $Uptime.Minutes)
    }
}

function Show-NetworkInfo {
    Show-Heading 'Network interfaces and local addresses'

    if (Test-CommandAvailable -Name 'Get-NetIPConfiguration') {
        Get-NetIPConfiguration -ErrorAction Stop |
            Format-List InterfaceAlias,
                InterfaceDescription,
                IPv4Address,
                IPv6Address,
                IPv4DefaultGateway,
                DNSServer |
            Out-Host
    }
    elseif (Test-CommandAvailable -Name 'ipconfig.exe') {
        & ipconfig.exe /all
    }
    else {
        throw 'Neither Get-NetIPConfiguration nor ipconfig.exe is available.'
    }
}

function Test-HostPing {
    Show-Heading 'Ping and latency'

    $Address = Read-TargetAddress

    if (-not (Test-CommandAvailable -Name 'ping.exe')) {
        throw 'ping.exe is not available.'
    }

    & ping.exe -n 4 $Address

    Write-Host ''
    Write-Host 'A host may block ICMP even when its services are available.'
}

function Show-DnsLookup {
    Show-Heading 'DNS lookup'

    $Address = Read-TargetAddress

    if (Test-CommandAvailable -Name 'Resolve-DnsName') {
        Resolve-DnsName -Name $Address -ErrorAction Stop |
            Format-Table -AutoSize |
            Out-Host
    }
    elseif (Test-CommandAvailable -Name 'nslookup.exe') {
        & nslookup.exe $Address
    }
    else {
        throw 'Neither Resolve-DnsName nor nslookup.exe is available.'
    }
}

function Show-PublicIP {
    Show-Heading 'Public IP address'

    Write-Host 'This sends a request to api.ipify.org.'
    Write-Host 'The service will see your public IP address.'
    Write-Host ''

    $Result = Invoke-RestMethod `
        -Uri 'https://api.ipify.org?format=json' `
        -TimeoutSec 15 `
        -ErrorAction Stop

    if ([string]::IsNullOrWhiteSpace([string]$Result.ip)) {
        throw 'The service returned an unexpected response.'
    }

    Write-Host ('Public IP: {0}' -f $Result.ip) -ForegroundColor Green
}

function Test-DownloadSpeed {
    Show-Heading 'Download speed test'

    Write-Host 'This downloads about 10 MB from Cloudflare.'
    Write-Host 'A temporary file is created and removed after the test.'
    Write-Host 'Mobile data charges may apply.'
    Write-Host 'Only download speed is measured, not upload speed.'
    Write-Host ''

    $Answer = Read-Host 'Continue? [y/N]'

    if ($Answer.Trim() -notmatch '^(?i:y|yes)$') {
        Write-Host 'Cancelled.'
        return
    }

    $TempFile = $null
    $Timer = [System.Diagnostics.Stopwatch]::new()

    try {
        $TempFile = [System.IO.Path]::GetTempFileName()
        $Timer.Start()

        Invoke-WebRequest `
            -Uri 'https://speed.cloudflare.com/__down?bytes=10000000' `
            -OutFile $TempFile `
            -UseBasicParsing `
            -TimeoutSec 120 `
            -ErrorAction Stop

        $Timer.Stop()

        $Bytes = (Get-Item -LiteralPath $TempFile -ErrorAction Stop).Length
        $Seconds = $Timer.Elapsed.TotalSeconds

        if ($Bytes -le 0 -or $Seconds -le 0) {
            throw 'Not enough data to calculate download speed.'
        }

        $Megabytes = $Bytes / 1000000
        $Mbps = ($Bytes * 8) / $Seconds / 1000000
        $MBps = $Bytes / $Seconds / 1000000

        Write-Host ''
        Write-Host ('Downloaded:    {0:N2} MB' -f $Megabytes)
        Write-Host ('Elapsed time:  {0:N2} seconds' -f $Seconds)
        Write-Host ('Average speed: {0:N2} Mbps' -f $Mbps) -ForegroundColor Green
        Write-Host ('Average speed: {0:N2} MB/s' -f $MBps)
        Write-Host ''
        Write-Host 'This is an approximate measurement to one server.'
        Write-Host 'HTTP overhead and temporary file writes are included.'
    }
    finally {
        $Timer.Stop()

        if (
            -not [string]::IsNullOrWhiteSpace($TempFile) -and
            (Test-Path -LiteralPath $TempFile)
        ) {
            Remove-Item `
                -LiteralPath $TempFile `
                -Force `
                -ErrorAction SilentlyContinue
        }
    }
}

function Show-ListeningPorts {
    Show-Heading 'Listening ports'

    $HasTcpCommand = Test-CommandAvailable -Name 'Get-NetTCPConnection'
    $HasUdpCommand = Test-CommandAvailable -Name 'Get-NetUDPEndpoint'

    if ($HasTcpCommand -and $HasUdpCommand) {
        Write-Host 'TCP:'

        Get-NetTCPConnection -ErrorAction Stop |
            Where-Object { $_.State -eq 'Listen' } |
            Sort-Object LocalPort |
            Select-Object LocalAddress, LocalPort, OwningProcess |
            Format-Table -AutoSize |
            Out-Host

        Write-Host 'UDP:'

        Get-NetUDPEndpoint -ErrorAction Stop |
            Sort-Object LocalPort |
            Select-Object LocalAddress, LocalPort, OwningProcess |
            Format-Table -AutoSize |
            Out-Host

        Write-Host 'OwningProcess is the process ID.'
        Write-Host 'UDP endpoints do not have a TCP-style listening state.'
    }
    elseif (Test-CommandAvailable -Name 'netstat.exe') {
        & netstat.exe -ano

        Write-Host ''
        Write-Host 'The fallback also includes established connections.'
    }
    else {
        throw 'No supported network socket inspection command is available.'
    }
}

function Show-Processes {
    Show-Heading 'Top 20 processes by accumulated CPU time'

    Get-Process -ErrorAction Stop |
        Sort-Object CPU -Descending |
        Select-Object -First 20 `
            Id,
            ProcessName,
            @{
                Name = 'CPU_seconds'
                Expression = {
                    if ($null -ne $_.CPU) {
                        [math]::Round($_.CPU, 2)
                    }
                }
            },
            @{
                Name = 'RAM_MB'
                Expression = {
                    [math]::Round($_.WorkingSet64 / 1MB, 1)
                }
            } |
        Format-Table -AutoSize |
        Out-Host

    Write-Host 'CPU_seconds is accumulated CPU time, not current CPU percentage.'
}

function Show-DiskInfo {
    Show-Heading 'Disk space'

    Get-CimInstance -ClassName Win32_LogicalDisk -ErrorAction Stop |
        Where-Object { $_.Size -gt 0 } |
        Select-Object `
            DeviceID,
            VolumeName,
            @{
                Name = 'Total_GB'
                Expression = {
                    [math]::Round($_.Size / 1GB, 2)
                }
            },
            @{
                Name = 'Free_GB'
                Expression = {
                    [math]::Round($_.FreeSpace / 1GB, 2)
                }
            },
            @{
                Name = 'Free_percent'
                Expression = {
                    [math]::Round(($_.FreeSpace / $_.Size) * 100, 1)
                }
            } |
        Format-Table -AutoSize |
        Out-Host

    Write-Host 'GB values use binary units: 1 GB here equals 1024^3 bytes.'
}

function Show-FileHash {
    Show-Heading 'SHA-256 file hash'

    $FilePath = Read-Host 'Enter a file path'

    if ([string]::IsNullOrWhiteSpace($FilePath)) {
        throw 'The file path cannot be empty.'
    }

    $FilePath = $FilePath.Trim()

    if ($FilePath.Length -ge 2) {
        $FirstCharacter = $FilePath.Substring(0, 1)
        $LastCharacter = $FilePath.Substring($FilePath.Length - 1, 1)

        if (
            ($FirstCharacter -eq '"' -and $LastCharacter -eq '"') -or
            ($FirstCharacter -eq "'" -and $LastCharacter -eq "'")
        ) {
            $FilePath = $FilePath.Substring(1, $FilePath.Length - 2)
        }
    }

    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        throw 'The file does not exist or is not accessible.'
    }

    Get-FileHash `
        -LiteralPath $FilePath `
        -Algorithm SHA256 `
        -ErrorAction Stop |
        Format-List Algorithm, Hash, Path |
        Out-Host
}

function Test-TcpPort {
    Show-Heading 'TCP port connectivity'

    Write-Host 'Test only your own devices or addresses you are authorized to check.'
    Write-Host ''

    $Address = Read-TargetAddress
    $PortText = Read-Host 'Enter a port number [1-65535]'
    $Port = 0

    if (-not [int]::TryParse($PortText, [ref]$Port)) {
        throw 'The port must be a number.'
    }

    if ($Port -lt 1 -or $Port -gt 65535) {
        throw 'The port must be between 1 and 65535.'
    }

    Write-Host ''
    Write-Host ('Connecting to {0}:{1}, timeout: 5 seconds...' -f $Address, $Port)

    $Client = [System.Net.Sockets.TcpClient]::new()

    try {
        $Task = $Client.ConnectAsync($Address, $Port)

        if (-not $Task.Wait(5000)) {
            Write-Host 'Connection timed out.' -ForegroundColor Yellow
            return
        }

        if ($Client.Connected) {
            Write-Host 'TCP connection established.' -ForegroundColor Green
        }
        else {
            Write-Host 'TCP connection could not be established.' -ForegroundColor Yellow
        }
    }
    catch {
        Write-Host 'Connection failed.' -ForegroundColor Yellow
        Write-Host 'The port may be closed or filtered, or the host may be unavailable.'
        Write-Host ('Details: {0}' -f $_.Exception.GetBaseException().Message)
    }
    finally {
        $Client.Dispose()
    }
}

function Save-DiagnosticReport {
    Show-Heading 'Save diagnostic report'

    $ReportDirectory = Join-Path -Path $HOME -ChildPath 'HostKit-reports'

    New-Item `
        -ItemType Directory `
        -Path $ReportDirectory `
        -Force `
        -ErrorAction Stop |
        Out-Null

    $Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $Suffix = [Guid]::NewGuid().ToString('N').Substring(0, 8)

    $ReportPath = Join-Path `
        -Path $ReportDirectory `
        -ChildPath ('report-{0}-{1}.txt' -f $Stamp, $Suffix)

    $Lines = [System.Collections.Generic.List[string]]::new()

    $Lines.Add(('{0} {1}' -f $AppName, $AppVersion))
    $Lines.Add(('Date: {0}' -f (Get-Date -Format o)))
    $Lines.Add(('Computer: {0}' -f $MachineName))
    $Lines.Add(('User: {0}' -f $CurrentUser))
    $Lines.Add(('PowerShell: {0}' -f $PSVersionTable.PSVersion))

    $Sections = [ordered]@{
        'Operating system' = {
            Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop |
                Select-Object Caption,
                    Version,
                    OSArchitecture,
                    LastBootUpTime,
                    TotalVisibleMemorySize,
                    FreePhysicalMemory |
                Format-List |
                Out-String -Width 220
        }

        'Network configuration' = {
            if (-not (Test-CommandAvailable -Name 'ipconfig.exe')) {
                throw 'ipconfig.exe is not available.'
            }

            & ipconfig.exe /all | Out-String -Width 220
        }

        'Disk space' = {
            Get-CimInstance -ClassName Win32_LogicalDisk -ErrorAction Stop |
                Select-Object DeviceID, VolumeName, Size, FreeSpace |
                Format-Table -AutoSize |
                Out-String -Width 220
        }

        'Connections and ports' = {
            if (-not (Test-CommandAvailable -Name 'netstat.exe')) {
                throw 'netstat.exe is not available.'
            }

            & netstat.exe -ano | Out-String -Width 220
        }
    }

    foreach ($Section in $Sections.GetEnumerator()) {
        $Lines.Add('')
        $Lines.Add(('=== {0} ===' -f $Section.Key))

        try {
            $Text = & $Section.Value
            $Lines.Add(($Text | Out-String -Width 220))
        }
        catch {
            $Lines.Add(('Section error: {0}' -f $_.Exception.Message))
        }
    }

    $Encoding = [System.Text.UTF8Encoding]::new($true)

    [System.IO.File]::WriteAllLines(
        $ReportPath,
        $Lines.ToArray(),
        $Encoding
    )

    Write-Host 'Report saved:' -ForegroundColor Green
    Write-Host $ReportPath
    Write-Host ''
    Write-Host 'The report includes usernames, computer names and network addresses.'
    Write-Host 'Review it before sharing it with anyone.'
}

function Show-Menu {
    Write-Host ''
    Write-Host '================================================' -ForegroundColor Cyan
    Write-Host ('Hello, {0}!' -f $MachineName) -ForegroundColor Green
    Write-Host ('{0} {1} | User: {2}' -f $AppName, $AppVersion, $CurrentUser)
    Write-Host '================================================' -ForegroundColor Cyan
    Write-Host ''
    Write-Host '  1. System information'
    Write-Host '  2. Network interfaces and local IP addresses'
    Write-Host '  3. Ping and latency'
    Write-Host '  4. DNS lookup'
    Write-Host '  5. Public IP address'
    Write-Host '  6. Download speed test'
    Write-Host '  7. Listening ports'
    Write-Host '  8. Processes'
    Write-Host '  9. Disk space'
    Write-Host ' 10. SHA-256 file hash'
    Write-Host ' 11. TCP port connectivity'
    Write-Host ' 12. Save diagnostic report'
    Write-Host '  0. Exit'
    Write-Host ''
}

function Start-HostKit {
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
        Write-Host 'This script is intended for Windows.' -ForegroundColor Red
        Write-Host 'Use hostkit.sh on Linux or Termux.'
        return
    }

    if ($PSVersionTable.PSVersion -lt [version]'5.1') {
        Write-Host 'PowerShell 5.1 or newer is required.' -ForegroundColor Red
        return
    }

    $OriginalSecurityProtocol = $null
    $SecurityProtocolChanged = $false

    try {
        if ($PSVersionTable.PSVersion.Major -eq 5) {
            try {
                $OriginalSecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol

                [System.Net.ServicePointManager]::SecurityProtocol = (
                    $OriginalSecurityProtocol -bor
                    [System.Net.SecurityProtocolType]::Tls12
                )

                $SecurityProtocolChanged = $true
            }
            catch {
                Write-Host 'Warning: TLS 1.2 could not be enabled for this session.' `
                    -ForegroundColor Yellow
            }
        }

        $Running = $true

        while ($Running) {
            Show-Menu
            $Choice = Read-Host 'Select an option'

            if ($null -eq $Choice) {
                break
            }

            try {
                switch ($Choice.Trim()) {
                    '1' {
                        Show-SystemInfo
                    }
                    '2' {
                        Show-NetworkInfo
                    }
                    '3' {
                        Test-HostPing
                    }
                    '4' {
                        Show-DnsLookup
                    }
                    '5' {
                        Show-PublicIP
                    }
                    '6' {
                        Test-DownloadSpeed
                    }
                    '7' {
                        Show-ListeningPorts
                    }
                    '8' {
                        Show-Processes
                    }
                    '9' {
                        Show-DiskInfo
                    }
                    '10' {
                        Show-FileHash
                    }
                    '11' {
                        Test-TcpPort
                    }
                    '12' {
                        Save-DiagnosticReport
                    }
                    '0' {
                        Write-Host ('Goodbye, {0}!' -f $MachineName)
                        $Running = $false
                    }
                    default {
                        Write-Host 'Invalid option. Select a number from 0 to 12.' `
                            -ForegroundColor Yellow
                    }
                }
            }
            catch {
                Write-Host ''
                Write-Host ('Error: {0}' -f $_.Exception.GetBaseException().Message) `
                    -ForegroundColor Red
            }

            if ($Running) {
                Wait-Menu
            }
        }
    }
    finally {
        if ($SecurityProtocolChanged) {
            [System.Net.ServicePointManager]::SecurityProtocol = $OriginalSecurityProtocol
        }
    }
}

Start-HostKit
