Назовём утилиту **NODEPULSE** — «пульс устройства». Сделаем ASCII-баннер и такое же интерактивное меню, как в Windows-версии.

Ниже — **полный файл `nodepulse.sh`** для Linux и Termux:

- информация о системе, процессоре и памяти;
- сетевые интерфейсы, ping и DNS;
- внешний IP и приблизительный тест скорости загрузки;
- локальные порты, процессы и диски;
- SHA-256 файла;
- проверка подключения к TCP-порту;
- сохранение диагностического отчёта.

**Root не требуется**, но Android может ограничивать доступ к сетевой и системной информации. Скрипт сообщает об ошибках и использует запасные варианты, где это возможно. Сам код и интерфейс — на ASCII, чтобы избежать проблем с кодировкой.

## Файл `nodepulse.sh`

```bash
#!/usr/bin/env bash
#
# NODEPULSE for Linux and Termux.
# Requires Bash 4 or newer.
# This source file is ASCII-only.
#

APP_NAME="NODEPULSE"
APP_VERSION="1.0"

IS_TERMUX=false

if [[ -n "${TERMUX_VERSION:-}" || "${PREFIX:-}" == *"/com.termux/"* ]]; then
    IS_TERMUX=true
fi

MACHINE_NAME="$(uname -n 2>/dev/null)"
MACHINE_NAME="${MACHINE_NAME:-unknown}"

CURRENT_USER="$(id -un 2>/dev/null)"
CURRENT_USER="${CURRENT_USER:-unknown}"

C_RESET=""
C_CYAN=""
C_GREEN=""
C_YELLOW=""
C_RED=""
C_DIM=""

if [[ -t 1 && "${TERM:-dumb}" != "dumb" && -z "${NO_COLOR:-}" ]]; then
    C_RESET=$'\033[0m'
    C_CYAN=$'\033[36m'
    C_GREEN=$'\033[32m'
    C_YELLOW=$'\033[33m'
    C_RED=$'\033[31m'
    C_DIM=$'\033[2m'
fi

has_command() {
    command -v "$1" >/dev/null 2>&1
}

print_error() {
    printf '%sError: %s%s\n' "$C_RED" "$*" "$C_RESET" >&2
}

print_warning() {
    printf '%sWarning: %s%s\n' "$C_YELLOW" "$*" "$C_RESET"
}

show_heading() {
    printf '\n%s=== %s ===%s\n\n' "$C_CYAN" "$1" "$C_RESET"
}

wait_menu() {
    local answer

    printf '\n'
    IFS= read -r -p "Press Enter to return to the menu..." answer || return 1
}

read_target_address() {
    local value

    if ! IFS= read -r -p "Enter a hostname or IP address without a URL or path: " value; then
        return 1
    fi

    if [[ -z "$value" ]]; then
        print_error "The address cannot be empty."
        return 1
    fi

    if [[ "$value" == -* ||
          "$value" == *"/"* ||
          "$value" == *"\\"* ||
          "$value" =~ [[:space:]] ]]; then
        print_error "Enter only a hostname or IP address."
        return 1
    fi

    TARGET_ADDRESS="$value"
}

show_system_info() {
    show_heading "System information"

    local os_name="Unknown"
    local cpu_name=""
    local cpu_count=""
    local uptime_seconds=""
    local uptime_whole=""
    local days=""
    local hours=""
    local minutes=""

    if "$IS_TERMUX"; then
        os_name="Android / Termux"

        if has_command getprop; then
            printf 'Android:      %s\n' "$(getprop ro.build.version.release)"
            printf 'Device:       %s\n' "$(getprop ro.product.model)"
            printf 'Manufacturer: %s\n' "$(getprop ro.product.manufacturer)"
        fi
    elif [[ -r /etc/os-release ]]; then
        os_name="$(
            (
                . /etc/os-release
                printf '%s' "${PRETTY_NAME:-Linux}"
            ) 2>/dev/null
        )"
    else
        os_name="Linux"
    fi

    printf 'Computer:     %s\n' "$MACHINE_NAME"
    printf 'User:         %s\n' "$CURRENT_USER"
    printf 'OS:           %s\n' "${os_name:-Linux}"
    printf 'Kernel:       %s\n' "$(uname -r)"
    printf 'Architecture: %s\n' "$(uname -m)"
    printf 'Bash:         %s\n' "$BASH_VERSION"

    if has_command nproc; then
        cpu_count="$(nproc 2>/dev/null)"
    elif has_command getconf; then
        cpu_count="$(getconf _NPROCESSORS_ONLN 2>/dev/null)"
    fi

    printf 'Logical CPUs: %s\n' "${cpu_count:-unknown}"

    if [[ -r /proc/cpuinfo ]]; then
        cpu_name="$(
            awk -F ': *' '
                /^(model name|Hardware|Processor)[[:space:]]*:/ {
                    print $2
                    exit
                }
            ' /proc/cpuinfo 2>/dev/null
        )"
    fi

    if [[ -n "$cpu_name" ]]; then
        printf 'CPU:          %s\n' "$cpu_name"
    fi

    if [[ -r /proc/meminfo ]]; then
        awk '
            /^MemTotal:/ { total = $2 }
            /^MemAvailable:/ { available = $2; have_available = 1 }
            /^MemFree:/ { free_mem = $2 }
            END {
                if (total > 0) {
                    printf "Total RAM:    %.2f GiB\n", total / 1048576
                    if (have_available) {
                        printf "Available RAM: %.2f GiB\n", available / 1048576
                    } else {
                        printf "Free RAM:     %.2f GiB\n", free_mem / 1048576
                    }
                }
            }
        ' /proc/meminfo
    elif has_command free; then
        free -h
    else
        print_warning "Memory information is unavailable."
    fi

    if [[ -r /proc/uptime ]]; then
        read -r uptime_seconds _ < /proc/uptime

        uptime_whole="${uptime_seconds%%.*}"

        if [[ "$uptime_whole" =~ ^[0-9]+$ ]]; then
            days=$((uptime_whole / 86400))
            hours=$((uptime_whole % 86400 / 3600))
            minutes=$((uptime_whole % 3600 / 60))

            printf 'Uptime:       %s days, %s hours, %s minutes\n' \
                "$days" "$hours" "$minutes"
        fi
    elif has_command uptime; then
        uptime
    fi
}

show_network_info() {
    show_heading "Network interfaces and local addresses"

    local shown=false

    if has_command ip; then
        if ip address show; then
            shown=true

            printf '\nIPv4 routes:\n'
            ip -4 route show || true

            printf '\nIPv6 routes:\n'
            ip -6 route show || true
        fi
    fi

    if ! "$shown" && has_command ifconfig; then
        if ifconfig -a; then
            shown=true
        fi
    fi

    if ! "$shown"; then
        print_warning "Network interface information is unavailable."
    fi

    if "$IS_TERMUX"; then
        printf '\n'
        printf '%s\n' \
            "Android may restrict interface, route and socket information." \
            "An empty result does not necessarily mean the network is offline."
    fi
}

test_host_ping() {
    show_heading "Ping and latency"

    read_target_address || return 1

    if ! has_command ping; then
        print_error "ping is not installed."
        return 1
    fi

    ping -n -c 4 -W 3 "$TARGET_ADDRESS"
    local status=$?

    printf '\n'
    printf '%s\n' \
        "A host may block ICMP even when its services are available."

    if (( status != 0 )); then
        print_warning "Ping failed or some probes did not receive replies."
    fi

    return "$status"
}

show_dns_lookup() {
    show_heading "DNS lookup"

    read_target_address || return 1

    if has_command dig; then
        dig +time=3 +tries=1 -x "$TARGET_ADDRESS" 2>/dev/null |
            cat >/dev/null
        # Use reverse lookup only for literal IP addresses when Python exists.
        local is_ip=false
        local python_command=""

        if has_command python3; then
            python_command="python3"
        elif has_command python; then
            python_command="python"
        fi

        if [[ -n "$python_command" ]]; then
            if "$python_command" - "$TARGET_ADDRESS" <<'PY'
import ipaddress
import sys

try:
    ipaddress.ip_address(sys.argv[1])
except ValueError:
    sys.exit(1)
PY
            then
                is_ip=true
            fi
        elif [[ "$TARGET_ADDRESS" == *":"* ||
                "$TARGET_ADDRESS" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            is_ip=true
        fi

        if "$is_ip"; then
            dig +time=3 +tries=1 -x "$TARGET_ADDRESS"
        else
            printf 'IPv4 records:\n'
            dig +time=3 +tries=1 "$TARGET_ADDRESS" A

            printf '\nIPv6 records:\n'
            dig +time=3 +tries=1 "$TARGET_ADDRESS" AAAA
        fi
    elif has_command nslookup; then
        nslookup "$TARGET_ADDRESS"
    elif has_command getent; then
        printf '%s\n\n' \
            "Using the system name resolver; results may include /etc/hosts."
        getent ahosts "$TARGET_ADDRESS"
    else
        print_error "Install dig, nslookup or getent to use this feature."
        return 1
    fi
}

show_public_ip() {
    show_heading "Public IP address"

    if ! has_command curl; then
        print_error "curl is required."
        return 1
    fi

    printf '%s\n' \
        "This sends an HTTPS request to api.ipify.org." \
        "The service will see your public IP address."
    printf '\n'

    local result

    if ! result="$(
        curl --fail --silent --show-error \
            --connect-timeout 5 \
            --max-time 15 \
            --max-filesize 1024 \
            'https://api.ipify.org'
    )"; then
        print_error "Could not retrieve the public IP address."
        return 1
    fi

    if [[ -z "$result" ||
          ! "$result" =~ ^[0-9A-Fa-f:.]+$ ]]; then
        print_error "The service returned an unexpected response."
        return 1
    fi

    printf '%sPublic IP: %s%s\n' "$C_GREEN" "$result" "$C_RESET"
}

test_download_speed() (
    show_heading "Download speed test"

    if ! has_command curl; then
        print_error "curl is required."
        return 1
    fi

    printf '%s\n' \
        "This downloads about 10 MB from Cloudflare." \
        "A temporary file is created and removed after the test." \
        "Mobile data charges may apply." \
        "Only download speed is measured, not upload speed."
    printf '\n'

    local answer
    local temp_file=""
    local stats=""

    IFS= read -r -p "Continue? [y/N]: " answer || return 1

    case "$answer" in
        y|Y|yes|YES|Yes)
            ;;
        *)
            printf 'Cancelled.\n'
            return 0
            ;;
    esac

    temp_file="$(mktemp "${TMPDIR:-/tmp}/nodepulse-speed.XXXXXXXX")" || {
        print_error "Could not create a temporary file."
        return 1
    }

    trap 'rm -f -- "$temp_file"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    printf '\nDownloading...\n'

    if ! stats="$(
        curl --fail --silent --show-error \
            --location \
            --proto '=https' \
            --proto-redir '=https' \
            --connect-timeout 10 \
            --max-time 120 \
            --max-filesize 11000000 \
            --output "$temp_file" \
            --write-out '%{size_download} %{time_total}' \
            'https://speed.cloudflare.com/__down?bytes=10000000'
    )"; then
        print_error "The download failed."
        return 1
    fi

    LC_ALL=C awk -v stats="$stats" '
        BEGIN {
            split(stats, values, /[[:space:]]+/)
            bytes = values[1] + 0
            seconds = values[2] + 0

            if (bytes <= 0 || seconds <= 0) {
                print "Not enough data to calculate download speed."
                exit 1
            }

            printf "\nDownloaded:    %.2f MB\n", bytes / 1000000
            printf "Elapsed time:  %.2f seconds\n", seconds
            printf "Average speed: %.2f Mbps\n", bytes * 8 / seconds / 1000000
            printf "Average speed: %.2f MB/s\n", bytes / seconds / 1000000
        }
    ' || return 1

    printf '\n'
    printf '%s\n' \
        "This is an approximate measurement to one server." \
        "Connection setup, HTTP overhead and file writes affect the result."
)

show_listening_ports() {
    show_heading "Listening ports"

    local shown=false

    if has_command ss; then
        if ss -lntu; then
            shown=true
        fi
    fi

    if ! "$shown" && has_command netstat; then
        if netstat -lntu; then
            shown=true
        fi
    fi

    if ! "$shown"; then
        print_error "Socket information is unavailable."
        printf '%s\n' \
            "Install ss or netstat if neither command is present." \
            "Android may deny access even when these tools are installed."
        return 1
    fi

    printf '\n'
    printf '%s\n' \
        "TCP entries are listening sockets." \
        "UDP endpoints do not have a TCP-style listening state." \
        "A local socket is not necessarily reachable from the Internet."
}

show_processes() {
    show_heading "Top 20 processes by CPU usage"

    if ! has_command ps; then
        print_error "ps is not installed."
        return 1
    fi

    local output=""

    if output="$(
        ps -eo pid,comm,pcpu,pmem,rss --sort=-pcpu 2>/dev/null
    )"; then
        printf '%s\n' "$output" | awk 'NR <= 21'

        printf '\n'
        printf '%s\n' \
            "RSS is resident memory in KiB." \
            "CPU percentage is reported by ps, not an instantaneous sample."
    else
        print_warning "Detailed process sorting is unavailable."
        ps -A
    fi

    if "$IS_TERMUX"; then
        printf '\n'
        printf '%s\n' \
            "Android normally limits visibility to accessible processes."
    fi
}

show_disk_info() {
    show_heading "Disk space"

    if ! has_command df; then
        print_error "df is not installed."
        return 1
    fi

    df -h

    if "$IS_TERMUX"; then
        printf '\nTermux home:\n'
        df -h -- "$HOME"

        if [[ -d "$HOME/storage/shared" ]]; then
            printf '\nShared storage:\n'
            df -h -- "$HOME/storage/shared"
        fi

        printf '\n'
        printf '%s\n' \
            "Shared storage access can be enabled with termux-setup-storage."
    fi
}

show_file_hash() {
    show_heading "SHA-256 file hash"

    local file_path=""
    local first=""
    local last=""

    IFS= read -r -p "Enter a file path: " file_path || return 1

    if [[ -z "$file_path" ]]; then
        print_error "The file path cannot be empty."
        return 1
    fi

    if (( ${#file_path} >= 2 )); then
        first="${file_path:0:1}"
        last="${file_path: -1}"

        if [[ "$first" == '"' && "$last" == '"' ]] ||
           [[ "$first" == "'" && "$last" == "'" ]]; then
            file_path="${file_path:1:${#file_path}-2}"
        fi
    fi

    case "$file_path" in
        "~")
            file_path="$HOME"
            ;;
        "~/"*)
            file_path="$HOME/${file_path:2}"
            ;;
    esac

    if [[ ! -f "$file_path" || ! -r "$file_path" ]]; then
        print_error "The file does not exist or is not readable."
        return 1
    fi

    if has_command sha256sum; then
        sha256sum -- "$file_path"
    elif has_command shasum; then
        shasum -a 256 -- "$file_path"
    elif has_command openssl; then
        printf 'File: %s\n' "$file_path"
        openssl dgst -sha256 < "$file_path"
    else
        print_error "Install sha256sum, shasum or openssl."
        return 1
    fi
}

test_tcp_port() {
    show_heading "TCP port connectivity"

    printf '%s\n\n' \
        "Test only devices or addresses you are authorized to check."

    read_target_address || return 1

    local port_text=""
    local port=0
    local python_command=""

    IFS= read -r -p "Enter a port number [1-65535]: " port_text || return 1

    if [[ ! "$port_text" =~ ^[0-9]{1,5}$ ]]; then
        print_error "The port must be a number between 1 and 65535."
        return 1
    fi

    port=$((10#$port_text))

    if (( port < 1 || port > 65535 )); then
        print_error "The port must be between 1 and 65535."
        return 1
    fi

    if has_command python3; then
        python_command="python3"
    elif has_command python; then
        python_command="python"
    fi

    printf '\nConnecting to %s:%s, total timeout: 5 seconds...\n' \
        "$TARGET_ADDRESS" "$port"

    if [[ -n "$python_command" ]]; then
        "$python_command" - "$TARGET_ADDRESS" "$port" <<'PY'
import queue
import socket
import sys
import threading

host = sys.argv[1]
port = int(sys.argv[2])
results = queue.Queue(maxsize=1)


def connect():
    try:
        with socket.create_connection((host, port), timeout=5):
            results.put((True, "TCP connection established."))
    except OSError as exc:
        results.put((False, str(exc)))


worker = threading.Thread(target=connect, daemon=True)
worker.start()

try:
    success, message = results.get(timeout=5)
except queue.Empty:
    print("Connection timed out, including DNS resolution.")
    sys.exit(1)

if success:
    print(message)
else:
    print("Connection failed.")
    print("The port may be closed or filtered, or the host may be unavailable.")
    print("Details: {}".format(message))
    sys.exit(1)
PY
        return $?
    fi

    if has_command timeout; then
        if timeout 5 bash -c \
            'exec 3<>"/dev/tcp/$1/$2"' \
            nodepulse-tcp "$TARGET_ADDRESS" "$port"; then
            printf '%sTCP connection established.%s\n' "$C_GREEN" "$C_RESET"
        else
            print_warning "Connection failed or timed out."
            return 1
        fi
    else
        print_error "Install Python or timeout to use this feature."
        return 1
    fi
}

report_network_configuration() {
    if has_command ip && ip address show; then
        printf '\nIPv4 routes:\n'
        ip -4 route show

        printf '\nIPv6 routes:\n'
        ip -6 route show
        return
    fi

    if has_command ifconfig; then
        ifconfig -a
    else
        printf 'Network configuration is unavailable.\n'
    fi
}

report_connections() {
    if has_command ss && ss -antu; then
        return 0
    fi

    if has_command netstat; then
        netstat -antu
    else
        printf 'Connection information is unavailable.\n'
    fi
}

save_diagnostic_report() (
    show_heading "Save diagnostic report"

    printf '%s\n' \
        "The report includes usernames, device names and network addresses." \
        "It is saved locally and is not uploaded anywhere."
    printf '\n'

    local answer=""
    local report_directory="$HOME/NODEPULSE-reports"
    local report_path=""
    local completed=false

    IFS= read -r -p "Create report? [y/N]: " answer || return 1

    case "$answer" in
        y|Y|yes|YES|Yes)
            ;;
        *)
            printf 'Cancelled.\n'
            return 0
            ;;
    esac

    umask 077

    if ! mkdir -p -- "$report_directory"; then
        print_error "Could not create the report directory."
        return 1
    fi

    report_path="$(
        mktemp "$report_directory/report-$(date +%Y%m%d-%H%M%S)-XXXXXXXX.txt"
    )" || {
        print_error "Could not create the report file."
        return 1
    }

    trap 'if ! "$completed"; then rm -f -- "$report_path"; fi' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    # Disable terminal color sequences inside the report.
    C_RESET=""
    C_CYAN=""
    C_GREEN=""
    C_YELLOW=""
    C_RED=""
    C_DIM=""

    if ! {
        printf '%s %s\n' "$APP_NAME" "$APP_VERSION"
        printf 'Date: %s\n' "$(date -Iseconds)"
        printf 'Computer: %s\n' "$MACHINE_NAME"
        printf 'User: %s\n' "$CURRENT_USER"

        show_system_info

        printf '\n=== Network configuration ===\n\n'
        report_network_configuration

        printf '\n=== Disk space ===\n\n'
        if has_command df; then
            df -h
        else
            printf 'df is not installed.\n'
        fi

        printf '\n=== Connections and ports ===\n\n'
        report_connections

        printf '\n=== Processes ===\n\n'
        if has_command ps; then
            ps -A
        else
            printf 'ps is not installed.\n'
        fi

        # Missing diagnostic data should not discard the other sections.
        true
    } > "$report_path" 2>&1; then
        print_error "Could not write the report."
        return 1
    fi

    completed=true

    printf '\nReport saved:\n%s\n' "$report_path"
    printf '\nReview it before sharing it with anyone.\n'
    printf 'Unavailable sections may contain command error messages.\n'
)

show_banner() {
    printf '%s' "$C_CYAN"

    cat <<'BANNER'

    _   _  ___  ____  _____ ____  _   _ _     ____  _____
   | \ | |/ _ \|  _ \| ____|  _ \| | | | |   / ___|| ____|
   |  \| | | | | | | |  _| | |_) | | | | |   \___ \|  _|
   | |\  | |_| | |_| | |___|  __/| |_| | |___ ___) | |___
   |_| \_|\___/|____/|_____|_|    \___/|_____|____/|_____|

          .____/\____.    KNOW YOUR DEVICE    .____/\____.

BANNER

    printf '%s' "$C_RESET"

    printf '  %s%s v%s%s' "$C_GREEN" "$APP_NAME" "$APP_VERSION" "$C_RESET"

    if "$IS_TERMUX"; then
        printf ' | Android / Termux\n'
    else
        printf ' | Linux\n'
    fi

    printf '  Host: %s | User: %s\n' "$MACHINE_NAME" "$CURRENT_USER"
    printf '%s  --------------------------------------------------------%s\n' \
        "$C_DIM" "$C_RESET"
}

show_menu() {
    show_banner

    cat <<'MENU'

   [01] System information
   [02] Network interfaces and local IP addresses
   [03] Ping and latency
   [04] DNS lookup
   [05] Public IP address
   [06] Download speed test
   [07] Listening ports
   [08] Processes
   [09] Disk space
   [10] SHA-256 file hash
   [11] TCP port connectivity
   [12] Save diagnostic report

   [00] Exit

MENU
}

start_nodepulse() {
    if (( BASH_VERSINFO[0] < 4 )); then
        print_error "Bash 4 or newer is required."
        return 1
    fi

    if [[ "$(uname -s 2>/dev/null)" != "Linux" ]]; then
        print_error "This script is intended for Linux and Android / Termux."
        return 1
    fi

    local choice=""

    while true; do
        show_menu

        if ! IFS= read -r -p "  nodepulse > " choice; then
            printf '\n'
            break
        fi

        case "$choice" in
            1|01)
                show_system_info
                ;;
            2|02)
                show_network_info
                ;;
            3|03)
                test_host_ping
                ;;
            4|04)
                show_dns_lookup
                ;;
            5|05)
                show_public_ip
                ;;
            6|06)
                test_download_speed
                ;;
            7|07)
                show_listening_ports
                ;;
            8|08)
                show_processes
                ;;
            9|09)
                show_disk_info
                ;;
            10)
                show_file_hash
                ;;
            11)
                test_tcp_port
                ;;
            12)
                save_diagnostic_report
                ;;
            0|00|q|Q|exit)
                printf '\n%sGoodbye, %s!%s\n' \
                    "$C_GREEN" "$MACHINE_NAME" "$C_RESET"
                break
                ;;
            *)
                print_warning "Select a number from 0 to 12."
                ;;
        esac

        wait_menu || break
    done
}

start_nodepulse
```

### Небольшая правка перед сохранением

В функции `show_dns_lookup` сразу после строки `if has_command dig; then` **не нужны эти две строки** — они выполняют лишний запрос и не влияют на результат:

```bash
dig +time=3 +tries=1 -x "$TARGET_ADDRESS" 2>/dev/null |
    cat >/dev/null
```

Удалите их. Начало ветки должно выглядеть так:

```bash
if has_command dig; then
    # Use reverse lookup only for literal IP addresses when Python exists.
    local is_ip=false
    local python_command=""
```

## Установка зависимостей

### Termux

```bash
pkg update
pkg install bash curl coreutils procps iproute2 dnsutils iputils net-tools python
```

Если хотите проверять хеши файлов из общей памяти телефона:

```bash
termux-setup-storage
```

Разрешите доступ к файлам в появившемся запросе Android.

### Ubuntu / Debian

```bash
sudo apt update
sudo apt install bash curl coreutils procps iproute2 dnsutils iputils-ping net-tools python3
```

## Запуск

Сохраните файл под именем `nodepulse.sh`, затем выполните:

```bash
bash nodepulse.sh
```

В обычном Linux также можно запускать напрямую:

```bash
chmod +x nodepulse.sh
./nodepulse.sh
```

**В Termux лучше использовать `bash nodepulse.sh`**: путь `/usr/bin/env` из первой строки скрипта на Android обычно отсутствует, а в общей памяти также может быть запрещён запуск исполняемых файлов.

Отчёты сохраняются в:

```text
~/NODEPULSE-reports/
```

**Важно:** тест скорости обращается к Cloudflare, а просмотр внешнего IP — к ipify. Остальная диагностика не отправляет отчёты на внешние серверы.
