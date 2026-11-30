# Disk space, physical storage health and file hashes.

function Get-NpDiskData {
    Get-CimInstance Win32_LogicalDisk -ErrorAction Stop |
        Where-Object { $_.Size -gt 0 } |
        Select-Object DeviceID,
            VolumeName,
            DriveType,
            @{
                Name = 'Total_GiB'
                Expression = {
                    [math]::Round($_.Size / 1GB, 2)
                }
            },
            @{
                Name = 'Free_GiB'
                Expression = {
                    [math]::Round($_.FreeSpace / 1GB, 2)
                }
            },
            @{
                Name = 'Free_percent'
                Expression = {
                    [math]::Round($_.FreeSpace / $_.Size * 100, 1)
                }
            }
}

function Show-NpDiskSpace {
    Show-NpHeading 'Disk space'

    Get-NpDiskData |
        Format-Table -AutoSize |
        Out-Host

    Write-Host 'GiB uses binary units: 1 GiB = 1024^3 bytes.'
}

function Get-NpStorageHealthData {
    Assert-NpCommand 'Get-PhysicalDisk'

    foreach ($Disk in (Get-PhysicalDisk -ErrorAction Stop)) {
        $Reliability = $null
        $ReliabilityError = $null

        if (Test-NpCommand 'Get-StorageReliabilityCounter') {
            try {
                $Reliability = $Disk |
                    Get-StorageReliabilityCounter -ErrorAction Stop
            }
            catch {
                $ReliabilityError = $_.Exception.GetBaseException().Message
            }
        }
        else {
            $ReliabilityError = 'Reliability counters are unavailable.'
        }

        $Temperature = $null
        $Wear = $null
        $PowerOnHours = $null
        $ReadErrors = $null
        $WriteErrors = $null

        if ($null -ne $Reliability) {
            $Temperature = $Reliability.Temperature
            $Wear = $Reliability.Wear
            $PowerOnHours = $Reliability.PowerOnHours
            $ReadErrors = $Reliability.ReadErrorsTotal
            $WriteErrors = $Reliability.WriteErrorsTotal
        }

        [pscustomobject]@{
            Name = $Disk.FriendlyName
            DeviceId = $Disk.DeviceId
            MediaType = [string]$Disk.MediaType
            BusType = [string]$Disk.BusType
            Size_GiB = [math]::Round($Disk.Size / 1GB, 2)
            HealthStatus = [string]$Disk.HealthStatus
            OperationalStatus = ($Disk.OperationalStatus -join ', ')
            Temperature_C = $Temperature
            Wear = $Wear
            PowerOnHours = $PowerOnHours
            ReadErrorsTotal = $ReadErrors
            WriteErrorsTotal = $WriteErrors
            ReliabilityError = $ReliabilityError
        }
    }
}

function Show-NpStorageHealth {
    Show-NpHeading 'Physical storage health'

    Get-NpStorageHealthData |
        Format-List |
        Out-Host

    Write-Host 'Counter support depends on the device, driver and controller.'
    Write-Host 'Missing values do not mean failure.'
    Write-Host 'Healthy does not guarantee that a disk has no problems.'
    Write-Host 'Wear interpretation depends on the storage provider.'
}

function Show-NpFileHash {
    Show-NpHeading 'SHA-256 file hash'

    $FilePath = Read-NpText `
        -Prompt 'File path' `
        -Value $script:NpContext.Options.Path `
        -Required

    if ($FilePath.Length -ge 2) {
        $First = $FilePath.Substring(0, 1)
        $Last = $FilePath.Substring($FilePath.Length - 1, 1)

        if (
            ($First -eq '"' -and $Last -eq '"') -or
            ($First -eq "'" -and $Last -eq "'")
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
