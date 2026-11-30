# System information, processes, event logs and services.

function Get-NpSystemData {
    $OS = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
    $CPUs = @(Get-CimInstance Win32_Processor -ErrorAction Stop)

    $Uptime = $null

    if ($null -ne $OS.LastBootUpTime) {
        $Uptime = [math]::Round(((Get-Date) - $OS.LastBootUpTime).TotalHours, 2)
    }

    [pscustomobject]@{
        Computer = $script:NpContext.Machine
        User = $script:NpContext.User
        PowerShell = [string]$PSVersionTable.PSVersion
        OS = $OS.Caption
        OSVersion = $OS.Version
        Architecture = $OS.OSArchitecture
        CPU = (($CPUs | ForEach-Object { $_.Name.Trim() }) -join '; ')
        LogicalCPUs = [Environment]::ProcessorCount
        TotalRAM_GiB = [math]::Round($OS.TotalVisibleMemorySize / 1MB, 2)
        FreeRAM_GiB = [math]::Round($OS.FreePhysicalMemory / 1MB, 2)
        LastBoot = $OS.LastBootUpTime
        UptimeHours = $Uptime
    }
}

function Show-NpSystemInfo {
    Show-NpHeading 'System information'
    Get-NpSystemData | Format-List | Out-Host
}

function Get-NpProcessData {
    param([int]$Limit = 20)

    Get-Process -ErrorAction Stop |
        Sort-Object CPU -Descending |
        Select-Object -First $Limit `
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
                Name = 'RAM_MiB'
                Expression = {
                    [math]::Round($_.WorkingSet64 / 1MB, 1)
                }
            }
}

function Show-NpProcesses {
    Show-NpHeading 'Top processes by accumulated CPU time'

    Get-NpProcessData |
        Format-Table -AutoSize |
        Out-Host

    Write-Host 'CPU_seconds is accumulated CPU time, not current CPU usage.'
}

function Get-NpProcessSnapshot {
    $Result = @{}

    foreach ($Process in (Get-Process -ErrorAction Stop)) {
        try {
            $CPU = $Process.CPU

            if ($null -eq $CPU) {
                continue
            }

            $StartTicks = $Process.StartTime.ToUniversalTime().Ticks
            $Key = '{0}:{1}' -f $Process.Id, $StartTicks

            $Result[$Key] = [pscustomobject]@{
                Id = $Process.Id
                Name = $Process.ProcessName
                CPU = [double]$CPU
                RAM = $Process.WorkingSet64
            }
        }
        catch {
            continue
        }
    }

    return $Result
}

function Show-NpMonitor {
    Show-NpHeading 'Live resource monitor'

    $Interval = Read-NpInteger `
        -Prompt 'Sampling interval in seconds' `
        -Value $script:NpContext.Options.IntervalSeconds `
        -Minimum 1 -Maximum 3600

    $SampleCount = Read-NpInteger `
        -Prompt 'Number of samples' `
        -Value $script:NpContext.Options.Samples `
        -Minimum 1 -Maximum 10000

    $Sort = Read-NpText `
        -Prompt 'Sort by CPU or RAM' `
        -Value $script:NpContext.Options.SortBy `
        -Default 'CPU'

    if ($Sort -notin @('CPU', 'RAM')) {
        throw 'Sort must be CPU or RAM.'
    }

    Write-Host '100% CPU means all logical processors are fully occupied.'
    Write-Host 'Some protected processes may be omitted.'
    Write-Host 'Press Q between updates to stop, or use Ctrl+C.'
    Write-Host ''

    $Before = Get-NpProcessSnapshot
    $Clock = [Diagnostics.Stopwatch]::StartNew()
    $PreviousTime = $Clock.Elapsed.TotalSeconds

    try {
        for ($Sample = 1; $Sample -le $SampleCount; $Sample++) {
            Start-Sleep -Seconds $Interval

            $After = Get-NpProcessSnapshot
            $CurrentTime = $Clock.Elapsed.TotalSeconds
            $Elapsed = $CurrentTime - $PreviousTime

            $Rows = @(
                foreach ($Key in $After.Keys) {
                    if (-not $Before.ContainsKey($Key)) {
                        continue
                    }

                    $Item = $After[$Key]
                    $Delta = $Item.CPU - $Before[$Key].CPU

                    if ($Delta -lt 0 -or $Elapsed -le 0) {
                        continue
                    }

                    $Percent = ($Delta / $Elapsed / [Environment]::ProcessorCount) * 100

                    [pscustomobject]@{
                        Id = $Item.Id
                        ProcessName = $Item.Name
                        CPU_percent = [math]::Round(
                            [math]::Min(100, [math]::Max(0, $Percent)), 2
                        )
                        RAM_MiB = [math]::Round($Item.RAM / 1MB, 1)
                    }
                }
            )

            $Property = 'CPU_percent'

            if ($Sort -eq 'RAM') {
                $Property = 'RAM_MiB'
            }

            Write-Host ('Sample {0}/{1} - {2}' -f
                $Sample, $SampleCount, (Get-Date -Format 'HH:mm:ss')) -ForegroundColor Green

            $Rows |
                Sort-Object $Property -Descending |
                Select-Object -First 20 |
                Format-Table -AutoSize |
                Out-Host

            $Before = $After
            $PreviousTime = $CurrentTime

            if (Test-NpStopKey) {
                break
            }
        }
    }
    finally {
        $Clock.Stop()
    }
}

function Get-NpEventData {
    param(
        [string]$LogName = 'System',
        [int]$Hours = 24,
        [int]$Maximum = 30
    )

    $Filter = @{
        LogName = $LogName
        StartTime = (Get-Date).AddHours(-$Hours)
        Level = @(1, 2, 3)
    }

    try {
        Get-WinEvent `
            -FilterHashtable $Filter `
            -MaxEvents $Maximum `
            -ErrorAction Stop |
            Select-Object TimeCreated, ProviderName, Id, LevelDisplayName, Message
    }
    catch {
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') {
            return
        }

        throw
    }
}

function Show-NpEvents {
    Show-NpHeading 'Recent Windows errors and warnings'

    $Log = Read-NpText `
        -Prompt 'Log: System or Application' `
        -Value $script:NpContext.Options.LogName `
        -Default 'System'

    if ($Log -notin @('System', 'Application')) {
        throw 'Only System and Application logs are supported.'
    }

    $Period = Read-NpInteger `
        -Prompt 'Look back in hours' `
        -Value $script:NpContext.Options.Hours `
        -Minimum 1 -Maximum 8760

    $Maximum = Read-NpInteger `
        -Prompt 'Maximum number of events' `
        -Value $script:NpContext.Options.MaxEvents `
        -Minimum 1 -Maximum 1000

    $Events = @(Get-NpEventData -LogName $Log -Hours $Period -Maximum $Maximum)

    if ($Events.Count -eq 0) {
        Write-Host 'No matching events found.' -ForegroundColor Green
        return
    }

    $Events | Format-List | Out-Host

    Write-Host 'Event messages may contain usernames, file paths and addresses.'
}

function Get-NpServiceData {
    param(
        [string]$Search,
        [switch]$OnlyAutoStopped
    )

    $Items = Get-CimInstance Win32_Service -ErrorAction Stop

    if (-not [string]::IsNullOrWhiteSpace($Search)) {
        $Items = $Items | Where-Object {
            $_.Name.IndexOf($Search, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
            $_.DisplayName.IndexOf($Search, [StringComparison]::OrdinalIgnoreCase) -ge 0
        }
    }

    if ($OnlyAutoStopped) {
        $Items = $Items | Where-Object {
            $_.StartMode -eq 'Auto' -and $_.State -ne 'Running'
        }
    }

    $Items |
        Sort-Object Name |
        Select-Object Name, DisplayName, State, StartMode, ProcessId
}

function Show-NpServices {
    Show-NpHeading 'Windows services'

    $Search = Read-NpText `
        -Prompt 'Search by name, empty for all' `
        -Value $script:NpContext.Options.ServiceName

    $OnlyAutoStopped = $script:NpContext.Options.AutoStopped

    if ($script:NpContext.Interactive) {
        $Answer = Read-Host 'Only stopped automatic services? [y/N]'
        $OnlyAutoStopped = ($Answer -match '^(?i:y|yes)$')
    }

    $Items = @(Get-NpServiceData -Search $Search -OnlyAutoStopped:$OnlyAutoStopped)

    $Items |
        Format-Table -AutoSize |
        Out-Host

    Write-Host ('Matching services: {0}' -f $Items.Count)
    Write-Host 'A stopped automatic service is not necessarily faulty.'

    if ($script:NpContext.Interactive) {
        $Exact = Read-Host 'Exact service name for dependencies, or Enter to skip'

        if (-not [string]::IsNullOrWhiteSpace($Exact)) {
            $Service = Get-Service -Name $Exact.Trim() -ErrorAction Stop

            Write-Host ''
            Write-Host 'Required services:'
            $Service.ServicesDependedOn |
                Select-Object Name, DisplayName, Status |
                Format-Table -AutoSize |
                Out-Host

            Write-Host 'Dependent services:'
            $Service.DependentServices |
                Select-Object Name, DisplayName, Status |
                Format-Table -AutoSize |
                Out-Host
        }
    }
}
