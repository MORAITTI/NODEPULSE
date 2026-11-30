# External security tools.
# Compatible with Windows PowerShell 5.1 and PowerShell 7.

$script:NpSecurityToolsRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'tools'

function Invoke-NpSecurityTool {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$DisplayName,

        [Parameter(Mandatory = $true)]
        [string]$RelativePath,

        [switch]$RequireKasperskySignature
    )

    Show-NpHeading $DisplayName

    $ExecutablePath = Join-Path $script:NpSecurityToolsRoot $RelativePath

    if (-not (Test-Path -LiteralPath $ExecutablePath -PathType Leaf)) {
        throw (
            'Tool not found: {0}. Download it from its official source and place it in this folder.' -f
            $ExecutablePath
        )
    }

    $Executable = Get-Item -LiteralPath $ExecutablePath -ErrorAction Stop
    $ExecutablePath = $Executable.FullName

    if ($Executable.Extension -ne '.exe') {
        throw 'Only executable files with the .exe extension are supported.'
    }

    $Signature = Get-AuthenticodeSignature `
        -LiteralPath $ExecutablePath `
        -ErrorAction Stop

    $Signer = '(none)'

    if ($null -ne $Signature.SignerCertificate) {
        $Signer = $Signature.SignerCertificate.Subject
    }

    $Hash = Get-FileHash `
        -LiteralPath $ExecutablePath `
        -Algorithm SHA256 `
        -ErrorAction Stop

    Write-Host ('Tool: {0}' -f $DisplayName)
    Write-Host ('File: {0}' -f $ExecutablePath)
    Write-Host ('Signature status: {0}' -f $Signature.Status)
    Write-Host ('Signer: {0}' -f $Signer)
    Write-Host ('SHA256: {0}' -f $Hash.Hash)
    Write-Host ''

    if ($RequireKasperskySignature) {
        if ($Signature.Status -ne 'Valid') {
            throw (
                'KVRT requires a valid digital signature. Current status: {0}. Download a fresh copy from the official website.' -f
                $Signature.Status
            )
        }

        if ($Signer -notmatch '(?i)kaspersky') {
            throw 'The certificate subject does not identify Kaspersky. Launch cancelled.'
        }
    }
    elseif ($Signature.Status -eq 'NotSigned') {
        Write-Host 'This executable is not digitally signed.' -ForegroundColor Yellow
        Write-Host 'Verify its official source and published checksum before continuing.'
        Write-Host ''
    }
    elseif ($Signature.Status -ne 'Valid') {
        throw (
            'The executable signature could not be validated. Status: {0}. Launch cancelled.' -f
            $Signature.Status
        )
    }

    Write-Host 'This external tool will run with administrator privileges.'
    Write-Host 'It may inspect files, processes, services and system settings.'
    Write-Host 'Depending on your choices, it may modify or remove detected items.'
    Write-Host 'Review detections before approving remediation.'
    Write-Host 'Save your work before continuing.'
    Write-Host ''

    if (-not (Confirm-NpOperation -Prompt ('Launch {0}?' -f $DisplayName))) {
        Write-Host 'Cancelled.'
        return
    }

    $Identity = [Security.Principal.WindowsIdentity]::GetCurrent()

    try {
        $Principal = [Security.Principal.WindowsPrincipal]::new($Identity)

        $IsAdministrator = $Principal.IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator
        )
    }
    finally {
        $Identity.Dispose()
    }

    $StartParameters = @{
        FilePath = $ExecutablePath
        WorkingDirectory = $Executable.DirectoryName
        Wait = $true
        PassThru = $true
        ErrorAction = 'Stop'
    }

    if (-not $IsAdministrator) {
        $StartParameters.Verb = 'RunAs'
    }

    Write-Host ('Starting {0}...' -f $DisplayName) -ForegroundColor Green

    $Process = Start-Process @StartParameters

    Write-Host ''
    Write-Host ('The launcher process has exited. Exit code: {0}' -f $Process.ExitCode)
    Write-Host 'An exit code alone does not establish whether the computer is clean.'
    Write-Host 'Review the tool window and its own scan logs.'
}

function Start-NpKvrt {
    Invoke-NpSecurityTool `
        -DisplayName 'Kaspersky Virus Removal Tool' `
        -RelativePath 'KVRT\KVRT.exe' `
        -RequireKasperskySignature
}

function Start-NpMinerSearch {
    Invoke-NpSecurityTool `
        -DisplayName 'MinerSearch' `
        -RelativePath 'MinerSearch\MinerSearch.exe'
}
