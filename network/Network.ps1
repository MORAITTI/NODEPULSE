# Network diagnostics.

function Show-NpNetworkInfo {
    Show-NpHeading 'Network interfaces and addresses'

    if (Test-NpCommand 'Get-NetIPConfiguration') {
        Get-NetIPConfiguration -ErrorAction Stop |
            Format-List InterfaceAlias,
                InterfaceDescription,
                IPv4Address,
                IPv6Address,
                IPv4DefaultGateway,
                IPv6DefaultGateway,
                DNSServer |
            Out-Host
    }
    else {
        Invoke-NpNative -Name 'ipconfig.exe' -Arguments @('/all')
    }
}

function Get-NpAdapterCounter {
    param($Object, [string]$Property)

    $Value = $Object.PSObject.Properties[$Property]

    if ($null -ne $Value -and $null -ne $Value.Value) {
        return $Value.Value
    }

    return $null
}

function Show-NpAdapterStats {
    Show-NpHeading 'Network adapter statistics'

    Assert-NpCommand 'Get-NetAdapter'
    Assert-NpCommand 'Get-NetAdapterStatistics'

    Get-NetAdapter -ErrorAction Stop |
        Select-Object Name, InterfaceDescription, Status, LinkSpeed, MacAddress |
        Format-Table -AutoSize |
        Out-Host

    $Interval = Read-NpInteger `
        -Prompt 'Traffic sampling interval in seconds' `
        -Value $script:NpContext.Options.IntervalSeconds `
        -Minimum 1 -Maximum 3600

    $Before = @{}

    foreach ($Item in (Get-NetAdapterStatistics -ErrorAction Stop)) {
        $Before[$Item.Name] = $Item
    }

    $Timer = [Diagnostics.Stopwatch]::StartNew()
    Start-Sleep -Seconds $Interval
    $After = @(Get-NetAdapterStatistics -ErrorAction Stop)
    $Timer.Stop()
    $Seconds = $Timer.Elapsed.TotalSeconds

    $Rows = foreach ($Item in $After) {
        if (-not $Before.ContainsKey($Item.Name)) {
            continue
        }

        $Previous = $Before[$Item.Name]
        $ReceivedDelta = [double]$Item.ReceivedBytes - [double]$Previous.ReceivedBytes
        $SentDelta = [double]$Item.SentBytes - [double]$Previous.SentBytes

        $ReceiveRate = $null
        $SendRate = $null

        if ($ReceivedDelta -ge 0 -and $SentDelta -ge 0 -and $Seconds -gt 0) {
            $ReceiveRate = [math]::Round($ReceivedDelta * 8 / $Seconds / 1000000, 3)
            $SendRate = [math]::Round($SentDelta * 8 / $Seconds / 1000000, 3)
        }

        [pscustomobject]@{
            Name = $Item.Name
            ReceivedBytes = $Item.ReceivedBytes
            SentBytes = $Item.SentBytes
            Receive_Mbps = $ReceiveRate
            Send_Mbps = $SendRate
            ReceivedErrors = Get-NpAdapterCounter $Item 'ReceivedPacketErrors'
            SentErrors = Get-NpAdapterCounter $Item 'OutboundPacketErrors'
            ReceivedDiscarded = Get-NpAdapterCounter $Item 'ReceivedDiscardedPackets'
            SentDiscarded = Get-NpAdapterCounter $Item 'OutboundDiscardedPackets'
        }
    }

    $Rows | Format-List | Out-Host

    Write-Host 'LinkSpeed is the negotiated link rate, not current traffic.'
    Write-Host 'Traffic rates use decimal Mbps. Missing counters are unavailable.'
}

function Show-NpPing {
    Show-NpHeading 'Ping and latency'

    $Address = Read-NpTarget

    Invoke-NpNative -Name 'ping.exe' -Arguments @(
        '-n', '4',
        '-w', ([string]($script:NpContext.Options.TimeoutSeconds * 1000)),
        $Address
    )

    Write-Host 'ICMP may be blocked even when application services are available.'
}

function Show-NpTrace {
    Show-NpHeading 'Trace route'

    $Address = Read-NpTarget

    Write-Host 'DNS resolution for intermediate hops is disabled.'
    Write-Host 'An asterisk does not necessarily mean that traffic is blocked.'
    Write-Host ''

    Invoke-NpNative -Name 'tracert.exe' -Arguments @(
        '-d',
        '-h', '20',
        '-w', ([string]($script:NpContext.Options.TimeoutSeconds * 1000)),
        $Address
    )
}

function Show-NpDns {
    Show-NpHeading 'Advanced DNS lookup'

    $Address = Read-NpTarget

    $Type = Read-NpText `
        -Prompt 'Record type: A, AAAA, MX, TXT, NS, SOA, CNAME, PTR' `
        -Value $script:NpContext.Options.RecordType `
        -Default 'A'

    $Type = $Type.ToUpperInvariant()

    if ($Type -notin @('A', 'AAAA', 'MX', 'TXT', 'NS', 'SOA', 'CNAME', 'PTR')) {
        throw 'Unsupported DNS record type.'
    }

    $Server = Read-NpText `
        -Prompt 'DNS server IP, empty for system DNS' `
        -Value $script:NpContext.Options.DnsServer

    if (-not [string]::IsNullOrWhiteSpace($Server)) {
        $Parsed = $null

        if (-not [Net.IPAddress]::TryParse($Server, [ref]$Parsed)) {
            throw 'The DNS server must be an IP address.'
        }

        Write-Host 'The selected DNS server will see the queried name.'
    }

    if (Test-NpCommand 'Resolve-DnsName') {
        $Parameters = @{
            Name = $Address
            Type = $Type
            ErrorAction = 'Stop'
        }

        if (-not [string]::IsNullOrWhiteSpace($Server)) {
            Write-Host 'System DNS response:' -ForegroundColor Green

            try {
                Resolve-DnsName @Parameters |
                    Format-List |
                    Out-Host
            }
            catch {
                Write-NpError $_
            }

            $Parameters.Server = $Server
            Write-Host 'Selected DNS server response:' -ForegroundColor Green
        }

        Resolve-DnsName @Parameters |
            Format-List |
            Out-Host
    }
    else {
        $Arguments = @('-type=' + $Type, $Address)

        if (-not [string]::IsNullOrWhiteSpace($Server)) {
            $Arguments += $Server
        }

        Invoke-NpNative -Name 'nslookup.exe' -Arguments $Arguments
    }

    Write-Host 'Different responses may be normal with CDNs or split DNS.'
    Write-Host 'TTL is shown when provided by the DNS command.'
}

function Show-NpPublicIP {
    Show-NpHeading 'Public IP address'

    Write-Host 'This sends an HTTPS request to api.ipify.org.'
    Write-Host 'The service will see your public IP address.'

    $Result = Invoke-RestMethod `
        -Uri 'https://api.ipify.org?format=json' `
        -TimeoutSec 15 `
        -ErrorAction Stop

    $Parsed = $null

    if (-not [Net.IPAddress]::TryParse([string]$Result.ip, [ref]$Parsed)) {
        throw 'The service returned an invalid IP address.'
    }

    Write-Host ('Public IP: {0}' -f $Parsed) -ForegroundColor Green
}

function Test-NpDownload {
    Show-NpHeading 'Download speed test'

    Write-Host 'Downloads about 10 MB from speed.cloudflare.com.'
    Write-Host 'A temporary file is created and removed after the test.'
    Write-Host 'Mobile data charges may apply.'
    Write-Host 'Only download speed is measured.'
    Write-Host ''

    if (-not (Confirm-NpOperation)) {
        Write-Host 'Cancelled.'
        return
    }

    $TempFile = $null
    $Timer = [Diagnostics.Stopwatch]::new()

    try {
        $TempFile = [IO.Path]::GetTempFileName()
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

        [pscustomobject]@{
            Downloaded_MB = [math]::Round($Bytes / 1000000, 2)
            Seconds = [math]::Round($Seconds, 2)
            Mbps = [math]::Round($Bytes * 8 / $Seconds / 1000000, 2)
            MB_per_second = [math]::Round($Bytes / $Seconds / 1000000, 2)
        } | Format-List | Out-Host

        Write-Host 'Approximate result to one server, including request and disk overhead.'
    }
    finally {
        $Timer.Stop()

        if ($TempFile -and (Test-Path -LiteralPath $TempFile)) {
            Remove-Item -LiteralPath $TempFile -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-NpConnectionData {
    if ((Test-NpCommand 'Get-NetTCPConnection') -and
        (Test-NpCommand 'Get-NetUDPEndpoint')) {

        $TCP = @(
            Get-NetTCPConnection -ErrorAction Stop |
                Select-Object LocalAddress, LocalPort,
                    RemoteAddress, RemotePort, State, OwningProcess
        )

        $UDP = @(
            Get-NetUDPEndpoint -ErrorAction Stop |
                Select-Object LocalAddress, LocalPort, OwningProcess
        )

        return [pscustomobject]@{
            TCP = $TCP
            UDP = $UDP
        }
    }

    return [pscustomobject]@{
        NativeOutput = Invoke-NpNative -Name 'netstat.exe' -Arguments @('-ano') -AsText
    }
}

function Show-NpPorts {
    Show-NpHeading 'Local listeners and endpoints'

    if ((Test-NpCommand 'Get-NetTCPConnection') -and
        (Test-NpCommand 'Get-NetUDPEndpoint')) {

        Write-Host 'TCP listeners:'

        Get-NetTCPConnection -ErrorAction Stop |
            Where-Object { $_.State -eq 'Listen' } |
            Sort-Object LocalPort |
            Select-Object LocalAddress, LocalPort, OwningProcess |
            Format-Table -AutoSize |
            Out-Host

        Write-Host 'UDP endpoints:'

        Get-NetUDPEndpoint -ErrorAction Stop |
            Sort-Object LocalPort |
            Select-Object LocalAddress, LocalPort, OwningProcess |
            Format-Table -AutoSize |
            Out-Host

        Write-Host 'OwningProcess is the PID.'
        Write-Host 'UDP endpoints do not have a TCP-style listening state.'
    }
    else {
        Invoke-NpNative -Name 'netstat.exe' -Arguments @('-ano')
        Write-Host 'The fallback includes established connections.'
    }
}

function Show-NpTcpTest {
    Show-NpHeading 'TCP connectivity'

    Write-Host 'Check only devices or services you are authorized to test.'

    $Address = Read-NpTarget
    $Port = Read-NpPort

    $Result = Invoke-NpTcpProbe `
        -Address $Address `
        -Port $Port `
        -TimeoutMilliseconds ($script:NpContext.Options.TimeoutSeconds * 1000)

    [pscustomobject]@{
        Target = $Address
        Port = $Port
        Connected = $Result.Success
        ConnectionTime_ms = $Result.Milliseconds
        Error = $Result.Error
    } | Format-List | Out-Host

    if (-not $Result.Success) {
        Write-Host 'The port may be closed or filtered, or the host may be unavailable.'
    }
}

function Test-NpStability {
    Show-NpHeading 'Connection stability test'

    Write-Host 'Check only devices or services you are authorized to test.'

    $Address = Read-NpTarget

    $Mode = Read-NpText `
        -Prompt 'Mode: ICMP or TCP' `
        -Value $script:NpContext.Options.Mode `
        -Default 'ICMP'

    $Mode = $Mode.ToUpperInvariant()

    if ($Mode -notin @('ICMP', 'TCP')) {
        throw 'Mode must be ICMP or TCP.'
    }

    $Port = $script:NpContext.Options.Port

    if ($Mode -eq 'TCP') {
        $Port = Read-NpPort
    }

    $Count = Read-NpInteger `
        -Prompt 'Number of checks' `
        -Value $script:NpContext.Options.Count `
        -Minimum 1 -Maximum 10000

    $Interval = Read-NpInteger `
        -Prompt 'Pause between checks in seconds' `
        -Value $script:NpContext.Options.IntervalSeconds `
        -Minimum 1 -Maximum 3600

    $Timeout = $script:NpContext.Options.TimeoutSeconds * 1000
    $Values = [Collections.Generic.List[double]]::new()
    $Attempted = 0
    $PingClient = [Net.NetworkInformation.Ping]::new()
    $Timer = [Diagnostics.Stopwatch]::StartNew()

    Write-Host 'Press Q between checks to stop, or use Ctrl+C.'

    try {
        for ($Index = 1; $Index -le $Count; $Index++) {
            $Attempted++
            $Success = $false
            $Milliseconds = $null
            $ErrorText = $null

            if ($Mode -eq 'TCP') {
                $Probe = Invoke-NpTcpProbe `
                    -Address $Address `
                    -Port $Port `
                    -TimeoutMilliseconds $Timeout

                $Success = $Probe.Success
                $Milliseconds = $Probe.Milliseconds
                $ErrorText = $Probe.Error
            }
            else {
                try {
                    $Reply = $PingClient.Send($Address, $Timeout)
                    $Success = ($Reply.Status -eq [Net.NetworkInformation.IPStatus]::Success)

                    if ($Success) {
                        $Milliseconds = [double]$Reply.RoundtripTime
                    }
                    else {
                        $ErrorText = [string]$Reply.Status
                    }
                }
                catch {
                    $ErrorText = $_.Exception.GetBaseException().Message
                }
            }

            if ($Success) {
                $Values.Add([double]$Milliseconds)

                Write-Host ('[{0}/{1}] OK: {2:N2} ms' -f
                    $Index, $Count, $Milliseconds) -ForegroundColor Green
            }
            else {
                Write-Host ('[{0}/{1}] Failed: {2}' -f
                    $Index, $Count, $ErrorText) -ForegroundColor Yellow
            }

            if (Test-NpStopKey) {
                break
            }

            if ($Index -lt $Count) {
                Start-Sleep -Seconds $Interval
            }
        }
    }
    finally {
        $Timer.Stop()
        $PingClient.Dispose()
    }

    $Minimum = $null
    $Average = $null
    $Maximum = $null
    $Range = $null

    if ($Values.Count -gt 0) {
        $Statistics = $Values | Measure-Object -Minimum -Maximum -Average
        $Minimum = [math]::Round($Statistics.Minimum, 2)
        $Average = [math]::Round($Statistics.Average, 2)
        $Maximum = [math]::Round($Statistics.Maximum, 2)
        $Range = [math]::Round($Statistics.Maximum - $Statistics.Minimum, 2)
    }

    [pscustomobject]@{
        Target = $Address
        Mode = $Mode
        Attempted = $Attempted
        Successful = $Values.Count
        Failed_percent = [math]::Round(
            (($Attempted - $Values.Count) / [double]$Attempted) * 100, 2
        )
        Minimum_ms = $Minimum
        Average_ms = $Average
        Maximum_ms = $Maximum
        Delay_range_ms = $Range
        Duration_seconds = [math]::Round($Timer.Elapsed.TotalSeconds, 2)
    } | Format-List | Out-Host

    if ($Mode -eq 'TCP') {
        Write-Host 'TCP mode measures connection setup, not ICMP round-trip latency.'
    }
    else {
        Write-Host 'ICMP failures do not necessarily mean application failure.'
    }

    Write-Host 'Delay_range_ms is max minus min, not a standardized jitter metric.'
}
