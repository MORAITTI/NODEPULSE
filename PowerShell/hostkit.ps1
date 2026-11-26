# HostKit для Windows PowerShell 5.1 и PowerShell 7 на Windows.
# Запуск: .\hostkit.ps1

$AppName = "HostKit"
$AppVersion = "1.0"
$MachineName = [Environment]::MachineName
$CurrentUser = [Environment]::UserName

function Show-Heading {
    param([string]$Text)

    Write-Host ""
    Write-Host "=== $Text ===" -ForegroundColor Cyan
    Write-Host ""
}

function Wait-Menu {
    Write-Host ""
    [void](Read-Host "Нажми Enter для возврата в меню")
}

function Read-TargetAddress {
    $Address = Read-Host "Домен или IP без http:// и пути"

    if (
        [string]::IsNullOrWhiteSpace($Address) -or
        $Address.StartsWith("-") -or
        $Address -match "[\s/]"
    ) {
        throw "Некорректный адрес."
    }

    return $Address
}

function Show-SystemInfo {
    Show-Heading "Информация о системе"

    Write-Host "Устройство:   $MachineName"
    Write-Host "Пользователь: $CurrentUser"
    Write-Host "PowerShell:   $($PSVersionTable.PSVersion)"
    Write-Host "ОС:           $([Environment]::OSVersion.VersionString)"
    Write-Host "64-битная ОС: $([Environment]::Is64BitOperatingSystem)"
    Write-Host "Процессоров:  $([Environment]::ProcessorCount)"

    $OS = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
    $CPU = Get-CimInstance Win32_Processor -ErrorAction Stop |
        Select-Object -First 1

    Write-Host "Название ОС:  $($OS.Caption)"
    Write-Host "Процессор:    $($CPU.Name)"
    Write-Host ("Память всего: {0:N2} ГБ" -f ($OS.TotalVisibleMemorySize / 1MB))
    Write-Host ("Свободно ОЗУ: {0:N2} ГБ" -f ($OS.FreePhysicalMemory / 1MB))
    Write-Host "Загрузка ОС:  $($OS.LastBootUpTime)"

    $Uptime = (Get-Date) - $OS.LastBootUpTime
    Write-Host ("Время работы: {0} дн. {1} ч. {2} мин." -f
        $Uptime.Days, $Uptime.Hours, $Uptime.Minutes)
}

function Show-NetworkInfo {
    Show-Heading "Сетевые интерфейсы"

    if (Get-Command Get-NetIPConfiguration -ErrorAction SilentlyContinue) {
        Get-NetIPConfiguration -ErrorAction Stop |
            Format-List InterfaceAlias, InterfaceDescription,
                IPv4Address, IPv6Address, IPv4DefaultGateway, DNSServer |
            Out-Host
    }
    else {
        & ipconfig /all
    }
}

function Test-HostPing {
    Show-Heading "Доступность и задержка"

    $Address = Read-TargetAddress

    Test-Connection -ComputerName $Address -Count 4 -ErrorAction Stop |
        Format-Table -AutoSize |
        Out-Host

    Write-Host "ICMP может блокироваться даже на работающем узле."
}

function Show-DnsLookup {
    Show-Heading "DNS-проверка"

    $Address = Read-TargetAddress

    if (Get-Command Resolve-DnsName -ErrorAction SilentlyContinue) {
        Resolve-DnsName -Name $Address -ErrorAction Stop |
            Format-Table -AutoSize |
            Out-Host
    }
    else {
        & nslookup $Address
    }
}

function Show-PublicIP {
    Show-Heading "Внешний IP"

    Write-Host "Запрос к api.ipify.org. Сервис увидит ваш внешний IP."

    $Result = Invoke-RestMethod `
        -Uri "https://api.ipify.org?format=json" `
        -TimeoutSec 15 `
        -ErrorAction Stop

    Write-Host ""
    Write-Host "Внешний IP: $($Result.ip)" -ForegroundColor Green
}

function Test-DownloadSpeed {
    Show-Heading "Скорость загрузки"

    Write-Host "Тест загрузит около 10 МБ с Cloudflare во временный файл."
    Write-Host "После теста временный файл будет удалён."
    Write-Host "Измеряется download, а не upload."
    Write-Host "На мобильном интернете будет расходоваться трафик."
    Write-Host ""

    $Answer = Read-Host "Продолжить? [y/N]"

    if ($Answer -notmatch "^(y|д)$") {
        Write-Host "Отменено."
        return
    }

    $TempFile = [IO.Path]::GetTempFileName()
    $Timer = [Diagnostics.Stopwatch]::new()

    try {
        $Timer.Start()

        Invoke-WebRequest `
            -Uri "https://speed.cloudflare.com/__down?bytes=10000000" `
            -OutFile $TempFile `
            -UseBasicParsing `
            -TimeoutSec 120 `
            -ErrorAction Stop

        $Timer.Stop()

        $Bytes = (Get-Item -LiteralPath $TempFile -ErrorAction Stop).Length
        $Seconds = $Timer.Elapsed.TotalSeconds

        if ($Seconds -le 0 -or $Bytes -le 0) {
            throw "Получено недостаточно данных для измерения."
        }

        $Megabytes = $Bytes / 1000000
        $Mbps = ($Bytes * 8) / $Seconds / 1000000
        $MBps = $Bytes / $Seconds / 1000000

        Write-Host ""
        Write-Host ("Загружено: {0:N2} МБ" -f $Megabytes)
        Write-Host ("Время: {0:N2} сек." -f $Seconds)
        Write-Host ("Средняя скорость: {0:N2} Мбит/с" -f $Mbps) -ForegroundColor Green
        Write-Host ("Средняя скорость: {0:N2} МБ/с" -f $MBps)
        Write-Host ""
        Write-Host "Результат включает накладные расходы HTTP и записи файла."
        Write-Host "Он зависит от сервера, Wi-Fi, VPN и текущей нагрузки."
    }
    finally {
        $Timer.Stop()

        if (Test-Path -LiteralPath $TempFile) {
            Remove-Item -LiteralPath $TempFile -Force -ErrorAction SilentlyContinue
        }
    }
}

function Show-ListeningPorts {
    Show-Heading "Слушающие порты"

    if (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue) {
        Write-Host "TCP:"

        Get-NetTCPConnection -State Listen -ErrorAction Stop |
            Sort-Object LocalPort |
            Select-Object LocalAddress, LocalPort, OwningProcess |
            Format-Table -AutoSize |
            Out-Host

        Write-Host "UDP:"

        Get-NetUDPEndpoint -ErrorAction Stop |
            Sort-Object LocalPort |
            Select-Object LocalAddress, LocalPort, OwningProcess |
            Format-Table -AutoSize |
            Out-Host
    }
    else {
        & netstat -ano
    }
}

function Show-Processes {
    Show-Heading "Процессы"

    Get-Process -ErrorAction Stop |
        Sort-Object CPU -Descending |
        Select-Object -First 20 `
            Id,
            ProcessName,
            @{Name = "CPU_seconds"; Expression = { $_.CPU }},
            @{Name = "RAM_MB"; Expression = {
                [math]::Round($_.WorkingSet64 / 1MB, 1)
            }} |
        Format-Table -AutoSize |
        Out-Host

    Write-Host "CPU_seconds — накопленное процессорное время, не текущая загрузка в процентах."
}

function Show-DiskInfo {
    Show-Heading "Свободное место"

    Get-CimInstance Win32_LogicalDisk -ErrorAction Stop |
        Where-Object { $_.Size -gt 0 } |
        Select-Object `
            DeviceID,
            VolumeName,
            @{Name = "Total_GB"; Expression = {
                [math]::Round($_.Size / 1GB, 2)
            }},
            @{Name = "Free_GB"; Expression = {
                [math]::Round($_.FreeSpace / 1GB, 2)
            }},
            @{Name = "Free_percent"; Expression = {
                [math]::Round(($_.FreeSpace / $_.Size) * 100, 1)
            }} |
        Format-Table -AutoSize |
        Out-Host
}

function Show-FileHash {
    Show-Heading "SHA-256 файла"

    $FilePath = Read-Host "Путь к файлу без внешних кавычек"

    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        throw "Файл не найден."
    }

    Get-FileHash -LiteralPath $FilePath -Algorithm SHA256 -ErrorAction Stop |
        Format-List |
        Out-Host
}

function Test-TcpPort {
    Show-Heading "Проверка TCP-порта"

    $Address = Read-TargetAddress
    $PortText = Read-Host "Порт [1–65535]"
    $Port = 0

    if (-not [int]::TryParse($PortText, [ref]$Port)) {
        throw "Порт должен быть числом."
    }

    if ($Port -lt 1 -or $Port -gt 65535) {
        throw "Порт должен быть от 1 до 65535."
    }

    Write-Host ""
    Write-Host "Проверяем ${Address}:$Port, ожидание до 5 секунд..."

    $Client = [Net.Sockets.TcpClient]::new()

    try {
        $Task = $Client.ConnectAsync($Address, $Port)

        if (-not $Task.Wait(5000)) {
            Write-Host "Превышено время ожидания." -ForegroundColor Yellow
            return
        }

        if ($Client.Connected) {
            Write-Host "TCP-соединение установлено." -ForegroundColor Green
        }
        else {
            Write-Host "Соединение не установлено." -ForegroundColor Yellow
        }
    }
    catch {
        Write-Host "Соединение не установлено: порт закрыт, фильтруется либо узел недоступен." `
            -ForegroundColor Yellow
    }
    finally {
        $Client.Dispose()
    }

    Write-Host "Проверяй только свои устройства или разрешённые адреса."
}

function Save-DiagnosticReport {
    Show-Heading "Диагностический отчёт"

    $ReportDirectory = Join-Path $HOME "HostKit-reports"

    New-Item `
        -ItemType Directory `
        -Path $ReportDirectory `
        -Force `
        -ErrorAction Stop | Out-Null

    $Stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $Suffix = [Guid]::NewGuid().ToString("N").Substring(0, 8)
    $ReportPath = Join-Path $ReportDirectory "report-$Stamp-$Suffix.txt"

    $Lines = [Collections.Generic.List[string]]::new()
    $Lines.Add("$AppName $AppVersion")
    $Lines.Add("Дата: $(Get-Date -Format o)")
    $Lines.Add("Устройство: $MachineName")
    $Lines.Add("Пользователь: $CurrentUser")
    $Lines.Add("PowerShell: $($PSVersionTable.PSVersion)")

    $Sections = [ordered]@{
        "Система" = {
            Get-CimInstance Win32_OperatingSystem -ErrorAction Stop |
                Select-Object Caption, Version, OSArchitecture,
                    LastBootUpTime, TotalVisibleMemorySize, FreePhysicalMemory |
                Format-List |
                Out-String -Width 220
        }
        "Сеть" = {
            & ipconfig /all | Out-String -Width 220
        }
        "Диски" = {
            Get-CimInstance Win32_LogicalDisk -ErrorAction Stop |
                Select-Object DeviceID, VolumeName, Size, FreeSpace |
                Format-Table -AutoSize |
                Out-String -Width 220
        }
        "Соединения и порты" = {
            & netstat -ano | Out-String -Width 220
        }
    }

    foreach ($Section in $Sections.GetEnumerator()) {
        $Lines.Add("")
        $Lines.Add("=== $($Section.Key) ===")

        try {
            $Text = & $Section.Value
            $Lines.Add(($Text | Out-String -Width 220))
        }
        catch {
            $Lines.Add("Ошибка получения раздела: $($_.Exception.Message)")
        }
    }

    $Lines | Set-Content -LiteralPath $ReportPath -Encoding UTF8 -ErrorAction Stop

    Write-Host "Отчёт сохранён:" -ForegroundColor Green
    Write-Host $ReportPath
    Write-Host ""
    Write-Host "В отчёте есть имя пользователя, устройства и сетевые адреса."
    Write-Host "Проверь содержимое перед отправкой другим людям."
}

function Show-Menu {
    Write-Host ""
    Write-Host "========================================" -ForegroundColor Cyan
    Write-Host "Привет, $MachineName!" -ForegroundColor Green
    Write-Host "$AppName $AppVersion | Пользователь: $CurrentUser"
    Write-Host "========================================" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  1. Информация о системе"
    Write-Host "  2. Сетевые интерфейсы и локальные IP"
    Write-Host "  3. Ping: доступность и задержка"
    Write-Host "  4. DNS-проверка"
    Write-Host "  5. Внешний IP"
    Write-Host "  6. Скорость загрузки интернета"
    Write-Host "  7. Слушающие порты"
    Write-Host "  8. Процессы"
    Write-Host "  9. Свободное место"
    Write-Host " 10. SHA-256 файла"
    Write-Host " 11. Проверка TCP-порта"
    Write-Host " 12. Сохранить диагностический отчёт"
    Write-Host "  0. Выход"
    Write-Host ""
}

$Running = $true

while ($Running) {
    Show-Menu
    $Choice = Read-Host "Выбери пункт"

    try {
        switch ($Choice) {
            "1"  { Show-SystemInfo }
            "2"  { Show-NetworkInfo }
            "3"  { Test-HostPing }
            "4"  { Show-DnsLookup }
            "5"  { Show-PublicIP }
            "6"  { Test-DownloadSpeed }
            "7"  { Show-ListeningPorts }
            "8"  { Show-Processes }
            "9"  { Show-DiskInfo }
            "10" { Show-FileHash }
            "11" { Test-TcpPort }
            "12" { Save-DiagnosticReport }
            "0"  {
                Write-Host "До встречи, $MachineName!"
                $Running = $false
            }
            default {
                Write-Host "Такого пункта нет." -ForegroundColor Yellow
            }
        }
    }
    catch {
        Write-Host ""
        Write-Host "Ошибка: $($_.Exception.Message)" -ForegroundColor Red
    }

    if ($Running) {
        Wait-Menu
    }
}
