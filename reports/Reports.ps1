# Diagnostic reports with selectable sections and partial masking.

function Get-NpReportCollectors {
    return [ordered]@{
        System = {
            Get-NpSystemData
        }

        Network = {
            $Adapters = @()
            $Configuration = @()
            $Native = $null

            if (Test-NpCommand 'Get-NetAdapter') {
                $Adapters = @(
                    Get-NetAdapter -ErrorAction Stop |
                        Select-Object Name,
                            InterfaceDescription,
                            Status,
                            MacAddress,
                            LinkSpeed
                )
            }

            if (Test-NpCommand 'Get-NetIPConfiguration') {
                $Configuration = @(
                    foreach ($Item in (Get-NetIPConfiguration -ErrorAction Stop)) {
                        [pscustomobject]@{
                            InterfaceAlias = $Item.InterfaceAlias
                            InterfaceDescription = $Item.InterfaceDescription
                            IPv4Addresses = @(
                                $Item.IPv4Address |
                                    ForEach-Object { $_.IPAddress }
                            )
                            IPv6Addresses = @(
                                $Item.IPv6Address |
                                    ForEach-Object { $_.IPAddress }
                            )
                            IPv4Gateways = @(
                                $Item.IPv4DefaultGateway |
                                    ForEach-Object { $_.NextHop }
                            )
                            IPv6Gateways = @(
                                $Item.IPv6DefaultGateway |
                                    ForEach-Object { $_.NextHop }
                            )
                            DnsServers = @(
                                $Item.DNSServer |
                                    ForEach-Object { $_.ServerAddresses }
                            )
                        }
                    }
                )
            }
            else {
                $Native = Invoke-NpNative `
                    -Name 'ipconfig.exe' `
                    -Arguments @('/all') `
                    -AsText
            }

            [pscustomobject]@{
                Adapters = $Adapters
                Configuration = $Configuration
                NativeOutput = $Native
            }
        }

        Storage = {
            $Health = @()
            $HealthError = $null

            try {
                $Health = @(Get-NpStorageHealthData)
            }
            catch {
                $HealthError = $_.Exception.GetBaseException().Message
            }

            [pscustomobject]@{
                LogicalDisks = @(Get-NpDiskData)
                PhysicalDisks = $Health
                PhysicalDiskError = $HealthError
            }
        }

        Connections = {
            Get-NpConnectionData
        }

        Processes = {
            Get-NpProcessData -Limit 50
        }

        Events = {
            [pscustomobject]@{
                System = @(
                    Get-NpEventData `
                        -LogName 'System' `
                        -Hours $script:NpContext.Options.Hours `
                        -Maximum $script:NpContext.Options.MaxEvents
                )
                Application = @(
                    Get-NpEventData `
                        -LogName 'Application' `
                        -Hours $script:NpContext.Options.Hours `
                        -Maximum $script:NpContext.Options.MaxEvents
                )
            }
        }

        Services = {
            Get-NpServiceData
        }
    }
}

function Protect-NpReportString {
    param([string]$Text)

    if ($null -eq $Text) {
        return $null
    }

    $Computer = $script:NpContext.Machine
    $User = $script:NpContext.User

    foreach ($Pair in @(
        @{ Value = $Computer; Replacement = '[COMPUTER]' },
        @{ Value = $User; Replacement = '[USER]' }
    )) {
        if (-not [string]::IsNullOrWhiteSpace($Pair.Value)) {
            $Text = [regex]::Replace(
                $Text,
                [regex]::Escape($Pair.Value),
                $Pair.Replacement,
                [Text.RegularExpressions.RegexOptions]::IgnoreCase
            )
        }
    }

    $Text = [regex]::Replace(
        $Text,
        '(?i)(?<![0-9a-f])(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}(?![0-9a-f])',
        '[MAC]'
    )

    $IPv4Pattern = '(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?![\w.])'

    $Text = [regex]::Replace(
        $Text,
        $IPv4Pattern,
        [Text.RegularExpressions.MatchEvaluator]{
            param($Match)

            $Address = $null

            if ([Net.IPAddress]::TryParse($Match.Value, [ref]$Address)) {
                return '[IP]'
            }

            return $Match.Value
        }
    )

    $IPv6Pattern = '(?i)(?<![0-9a-z:])(?:[0-9a-f]{0,4}:){2,}[0-9a-f:.]*(?:%[0-9a-z_.-]+)?'

    $Text = [regex]::Replace(
        $Text,
        $IPv6Pattern,
        [Text.RegularExpressions.MatchEvaluator]{
            param($Match)

            $Address = $null

            if (
                [Net.IPAddress]::TryParse($Match.Value, [ref]$Address) -and
                $Address.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetworkV6
            ) {
                return '[IP]'
            }

            return $Match.Value
        }
    )

    return $Text
}

function Protect-NpReportValue {
    param(
        [AllowNull()]
        [object]$Value
    )

    if ($null -eq $Value) {
        return $null
    }

    if ($Value -is [string]) {
        return Protect-NpReportString $Value
    }

    if ($Value -is [Collections.IDictionary]) {
        $Result = [ordered]@{}

        foreach ($Key in $Value.Keys) {
            $Result[$Key] = Protect-NpReportValue -Value $Value[$Key]
        }

        return $Result
    }

    if ($Value -is [Collections.IEnumerable]) {
        $Result = @(
            foreach ($Item in $Value) {
                Protect-NpReportValue -Value $Item
            }
        )

        return ,$Result
    }

    if ($Value -is [pscustomobject]) {
        $Result = [ordered]@{}

        foreach ($Property in $Value.PSObject.Properties) {
            $Result[$Property.Name] = Protect-NpReportValue -Value $Property.Value
        }

        return [pscustomobject]$Result
    }

    return $Value
}

function ConvertTo-NpTextReport {
    param($Report)

    $Lines = [Collections.Generic.List[string]]::new()

    $Lines.Add(('{0} {1}' -f $Report.Application, $Report.Version))
    $Lines.Add(('Date: {0}' -f $Report.CreatedAt))
    $Lines.Add(('Computer: {0}' -f $Report.Computer))
    $Lines.Add(('User: {0}' -f $Report.User))
    $Lines.Add(('Partial masking: {0}' -f $Report.PartialMasking))
    $Lines.Add('')
    $Lines.Add('Review this report before sharing it.')
    $Lines.Add('Masking does not guarantee removal of all sensitive information.')

    foreach ($Section in $Report.Sections) {
        $Lines.Add('')
        $Lines.Add(('=== {0} ===' -f $Section.Name))
        $Lines.Add(('Success: {0}' -f $Section.Success))

        if ($Section.Success) {
            $Lines.Add(($Section.Data | ConvertTo-Json -Depth 16))
        }
        else {
            $Lines.Add(('Error: {0}' -f $Section.Error))
        }
    }

    return ($Lines -join [Environment]::NewLine)
}

function Save-NpReport {
    Show-NpHeading 'Save diagnostic report'

    $Collectors = Get-NpReportCollectors
    $Sections = @($script:NpContext.Options.ReportSections)
    $ReportFormat = $script:NpContext.Options.Format
    $Mask = $script:NpContext.Options.MaskSensitive
    $Directory = $script:NpContext.Options.OutputDirectory

    Write-Host 'Reports may contain usernames, computer names, IP addresses,'
    Write-Host 'MAC addresses, process names, services and Windows event messages.'
    Write-Host 'Partial masking is not a complete anonymization tool.'
    Write-Host 'Reports stay on this computer and are not uploaded.'
    Write-Host ''

    if ($script:NpContext.Interactive) {
        Write-Host ('Available sections: {0}' -f ($Collectors.Keys -join ', '))

        $Text = Read-NpText `
            -Prompt 'Sections separated by commas, or All' `
            -Default 'All'

        if ($Text -eq 'All') {
            $Sections = @($Collectors.Keys)
        }
        else {
            $Sections = @(
                $Text.Split(',') |
                    ForEach-Object { $_.Trim() } |
                    Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
            )
        }

        $ReportFormat = Read-NpText `
            -Prompt 'Format: Text or Json' `
            -Default 'Text'

        $Answer = Read-Host 'Partially mask computer, user, IP and MAC values? [y/N]'
        $Mask = ($Answer -match '^(?i:y|yes)$')

        $Directory = Read-NpText `
            -Prompt 'Output directory, empty for default'
    }

    if ($ReportFormat -notin @('Text', 'Json')) {
        throw 'Report format must be Text or Json.'
    }

    if ($Sections.Count -eq 0) {
        throw 'Select at least one report section.'
    }

    $CanonicalSections = [Collections.Generic.List[string]]::new()

    foreach ($Section in $Sections) {
        $Canonical = @(
            $Collectors.Keys |
                Where-Object { $_ -eq $Section }
        )

        if ($Canonical.Count -eq 0) {
            throw ('Unknown report section: {0}' -f $Section)
        }

        if (-not $CanonicalSections.Contains($Canonical[0])) {
            $CanonicalSections.Add($Canonical[0])
        }
    }

    if (-not (Confirm-NpOperation -Prompt 'Create this diagnostic report?')) {
        Write-Host 'Cancelled.'
        return
    }

    if ([string]::IsNullOrWhiteSpace($Directory)) {
        $Directory = Join-Path $HOME 'NODEPULSE-reports'
    }

    $Directory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
        $Directory
    )

    New-Item `
        -ItemType Directory `
        -Path $Directory `
        -Force `
        -ErrorAction Stop |
        Out-Null

    $Results = [Collections.Generic.List[object]]::new()

    foreach ($Section in $CanonicalSections) {
        Write-Host ('Collecting: {0}' -f $Section)

        try {
            $Collector = $Collectors[$Section]
            $Data = @(& $Collector)

            $Results.Add([pscustomobject]@{
                Name = $Section
                Success = $true
                Data = $Data
                Error = $null
            })
        }
        catch {
            $Results.Add([pscustomobject]@{
                Name = $Section
                Success = $false
                Data = $null
                Error = $_.Exception.GetBaseException().Message
            })
        }
    }

    $Report = [pscustomobject]@{
        Application = $script:NpContext.AppName
        Version = $script:NpContext.Version
        CreatedAt = (Get-Date -Format o)
        Computer = $script:NpContext.Machine
        User = $script:NpContext.User
        PartialMasking = $Mask
        Sections = $Results.ToArray()
    }

    if ($Mask) {
        $Report = Protect-NpReportValue -Value $Report
    }

    $Extension = 'txt'

    if ($ReportFormat -eq 'Json') {
        $Extension = 'json'
        $Content = $Report | ConvertTo-Json -Depth 20
    }
    else {
        $Content = ConvertTo-NpTextReport -Report $Report
    }

    $Filename = 'report-{0}-{1}.{2}' -f
        (Get-Date -Format 'yyyyMMdd-HHmmss'),
        ([Guid]::NewGuid().ToString('N').Substring(0, 8)),
        $Extension

    $ReportPath = Join-Path $Directory $Filename
    $Encoding = [Text.UTF8Encoding]::new($true)

    [IO.File]::WriteAllText($ReportPath, $Content, $Encoding)

    Write-Host ''
    Write-Host 'Report saved:' -ForegroundColor Green
    Write-Host $ReportPath
    Write-Host 'Review the complete file before sharing it.'
}
