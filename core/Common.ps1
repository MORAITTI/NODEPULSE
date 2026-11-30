# Shared helpers.

function Show-NpHeading {
    param([string]$Text)

    Write-Host ''
    Write-Host ('=== {0} ===' -f $Text) -ForegroundColor Cyan
    Write-Host ''
}

function Wait-NpMenu {
    Write-Host ''
    [void](Read-Host 'Press Enter to return')
}

function Write-NpError {
    param($Record)

    Write-Host ''

    if ($null -ne $Record.Exception) {
        $Message = $Record.Exception.GetBaseException().Message
    }
    else {
        $Message = [string]$Record
    }

    Write-Host ('Error: {0}' -f $Message) -ForegroundColor Red
}

function Test-NpCommand {
    param([string]$Name)

    return ($null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue))
}

function Assert-NpCommand {
    param([string]$Name)

    if (-not (Test-NpCommand $Name)) {
        throw ('Required command is unavailable: {0}' -f $Name)
    }
}

function Read-NpText {
    param(
        [string]$Prompt,
        [string]$Value,
        [string]$Default,
        [switch]$Required
    )

    if ($script:NpContext.Interactive) {
        $Label = $Prompt

        if (-not [string]::IsNullOrWhiteSpace($Default)) {
            $Label = '{0} [{1}]' -f $Prompt, $Default
        }

        $Value = Read-Host $Label
    }

    if ([string]::IsNullOrWhiteSpace($Value)) {
        $Value = $Default
    }

    if ($Required -and [string]::IsNullOrWhiteSpace($Value)) {
        throw ('A value is required: {0}' -f $Prompt)
    }

    if ($null -eq $Value) {
        return ''
    }

    return $Value.Trim()
}

function Read-NpInteger {
    param(
        [string]$Prompt,
        [int]$Value,
        [int]$Minimum,
        [int]$Maximum
    )

    $Text = Read-NpText -Prompt $Prompt -Value ([string]$Value) -Default ([string]$Value)
    $Number = 0

    if (-not [int]::TryParse($Text, [ref]$Number)) {
        throw ('Expected a number: {0}' -f $Prompt)
    }

    if ($Number -lt $Minimum -or $Number -gt $Maximum) {
        throw ('Value must be between {0} and {1}.' -f $Minimum, $Maximum)
    }

    return $Number
}

function Confirm-NpOperation {
    param([string]$Prompt = 'Continue?')

    if ($script:NpContext.Options.Yes) {
        return $true
    }

    if (-not $script:NpContext.Interactive) {
        throw 'This operation requires confirmation. Add -Yes to continue.'
    }

    $Answer = Read-Host ('{0} [y/N]' -f $Prompt)
    return ($Answer -match '^(?i:y|yes)$')
}

function Read-NpTarget {
    $Address = Read-NpText `
        -Prompt 'Hostname or IP address' `
        -Value $script:NpContext.Options.Target `
        -Required

    if ($Address.StartsWith('-') -or $Address -match '[\s/\\]') {
        throw 'Enter a hostname or IP address without a URL or path.'
    }

    $Parsed = $null

    if ([Net.IPAddress]::TryParse($Address, [ref]$Parsed)) {
        return $Address
    }

    if ([Uri]::CheckHostName($Address) -ne [UriHostNameType]::Dns) {
        throw 'Invalid hostname or IP address.'
    }

    return $Address
}

function Read-NpPort {
    return Read-NpInteger `
        -Prompt 'TCP port' `
        -Value $script:NpContext.Options.Port `
        -Minimum 1 `
        -Maximum 65535
}

function Read-NpUrl {
    $Text = Read-NpText `
        -Prompt 'HTTP or HTTPS URL' `
        -Value $script:NpContext.Options.Url `
        -Required

    $Parsed = $null

    if (-not [Uri]::TryCreate($Text, [UriKind]::Absolute, [ref]$Parsed)) {
        throw 'Invalid absolute URL.'
    }

    if ($Parsed.Scheme -notin @('http', 'https')) {
        throw 'Only HTTP and HTTPS URLs are supported.'
    }

    if ([string]::IsNullOrWhiteSpace($Parsed.Host)) {
        throw 'The URL must contain a hostname.'
    }

    if (-not [string]::IsNullOrEmpty($Parsed.UserInfo)) {
        throw 'URLs containing a username or password are not allowed.'
    }

    return $Parsed
}

function Invoke-NpNative {
    param(
        [string]$Name,
        [string[]]$Arguments = @(),
        [switch]$AsText
    )

    Assert-NpCommand $Name

    $Output = @(& $Name @Arguments 2>&1)
    $Code = $LASTEXITCODE

    if ($Code -ne 0) {
        throw ('{0} exited with code {1}.{2}{3}' -f
            $Name, $Code, [Environment]::NewLine, ($Output -join [Environment]::NewLine))
    }

    if ($AsText) {
        return ($Output -join [Environment]::NewLine)
    }

    $Output | Out-Host
}

function Invoke-NpTcpProbe {
    param(
        [string]$Address,
        [int]$Port,
        [int]$TimeoutMilliseconds = 5000
    )

    $Client = [Net.Sockets.TcpClient]::new()
    $Timer = [Diagnostics.Stopwatch]::StartNew()

    try {
        $Task = $Client.ConnectAsync($Address, $Port)

        if (-not $Task.Wait($TimeoutMilliseconds)) {
            throw [TimeoutException]::new('TCP connection timed out.')
        }

        $Task.GetAwaiter().GetResult()
        $Timer.Stop()

        return [pscustomobject]@{
            Success = $Client.Connected
            Milliseconds = [math]::Round($Timer.Elapsed.TotalMilliseconds, 2)
            Error = $null
        }
    }
    catch {
        $Timer.Stop()

        return [pscustomobject]@{
            Success = $false
            Milliseconds = $null
            Error = $_.Exception.GetBaseException().Message
        }
    }
    finally {
        $Client.Dispose()
    }
}

function Test-NpStopKey {
    try {
        if (-not [Console]::IsInputRedirected -and [Console]::KeyAvailable) {
            $Key = [Console]::ReadKey($true)
            return ($Key.Key -eq [ConsoleKey]::Q)
        }
    }
    catch {
        return $false
    }

    return $false
}
