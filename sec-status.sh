aiwass@sephiroth:~$ sudo cat /usr/local/bin/sec-status 
[sudo] password for aiwass: 
#!/usr/bin/env bash

# ================================================================
#
#       SEPHIROTH CYBER-DEFENSE OPERATIONS CENTER
#
#       sec-status v2.1.1
#       Linux Security Monitoring Framework
#
#       Author: Ata Eskandarifar (sephiroth)
#       License: MIT
#
# ================================================================

set -uo pipefail

readonly APP_NAME="sec-status"
readonly VERSION="2.1.1"

# ================================================================
# CONFIGURATION
# ================================================================

WATCH_MODE=false
REFRESH_INTERVAL=5
COLOR_ENABLED=true
PRIVILEGED=false

MAX_BANNED_IPS=5
MAX_SOCKETS=12
MAX_FIREWALL_EVENTS=8

# ================================================================
# COLORS
# ================================================================

if [[ ! -t 1 || -n "${NO_COLOR:-}" ]]; then
    COLOR_ENABLED=false
fi

if [[ "$COLOR_ENABLED" == true ]]; then
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    YELLOW='\033[0;33m'
    BLUE='\033[0;34m'
    CYAN='\033[0;36m'
    MAGENTA='\033[0;35m'
    WHITE='\033[1;37m'
    GRAY='\033[0;90m'
    RESET='\033[0m'
else
    RED=''
    GREEN=''
    YELLOW=''
    BLUE=''
    CYAN=''
    MAGENTA=''
    WHITE=''
    GRAY=''
    RESET=''
fi

# ================================================================
# OUTPUT FUNCTIONS
# ================================================================

c() {
    local color="$1"
    shift

    printf '%b%s%b' "$color" "$*" "$RESET"
}

line() {
    printf '%b\n' "${GRAY}----------------------------------------------------------------${RESET}"
}

section() {
    local title="$1"
    local color="${2:-$CYAN}"

    printf '\n'
    c "$color" "  [ $title ]"
    printf '\n'

    line
}

section_end() {
    line
}

info() {
    local label="$1"
    local value="$2"
    local color="${3:-$WHITE}"

    printf "  %-24s : " "$label"
    c "$color" "$value"
    printf '\n'
}

status_line() {
    local label="$1"
    local state="$2"

    printf "  %-24s : " "$label"

    case "$state" in
        active|enabled|running|protected|enforcing|full)
            c "$GREEN" "$state"
            ;;
        inactive|disabled|stopped|none|unavailable)
            c "$YELLOW" "$state"
            ;;
        failed|error|disabled-protection)
            c "$RED" "$state"
            ;;
        *)
            c "$WHITE" "$state"
            ;;
    esac

    printf '\n'
}

warning() {
    c "$YELLOW" "  [!] $*"
    printf '\n'
}

error() {
    c "$RED" "  [ERROR] $*"
    printf '\n'
}

success() {
    c "$GREEN" "  [+] $*"
    printf '\n'
}

# ================================================================
# DEPENDENCY CHECK
# ================================================================

check_dependencies() {

    local missing=()

    local required_commands=(
        awk
        sed
        grep
        date
        sleep
        df
        hostname
        uname
        tail
        head
        cut
        tr
    )

    local cmd

    for cmd in "${required_commands[@]}"; do

        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing+=("$cmd")
        fi

    done

    if ((${#missing[@]} > 0)); then
        error "Missing required commands: ${missing[*]}"
        exit 1
    fi
}

# ================================================================
# PRIVILEGE MANAGEMENT
# ================================================================

init_privileges() {

    if [[ "$EUID" -eq 0 ]]; then
        PRIVILEGED=true
        return
    fi

    if ! command -v sudo >/dev/null 2>&1; then

        PRIVILEGED=false

        warning "sudo is unavailable. Running with limited privileges."

        return
    fi

    printf '\n'

    c "$YELLOW" "  Requesting administrator privileges..."
    printf '\n'

    if sudo -v; then

        PRIVILEGED=true

        success "Administrator privileges available."

    else

        PRIVILEGED=false

        warning "Privilege elevation failed. Some information may be unavailable."

    fi
}

run_priv() {

    if [[ "$EUID" -eq 0 ]]; then

        "$@"

    elif [[ "$PRIVILEGED" == true ]]; then

        sudo -n "$@"

    else

        "$@"

    fi
}

# ================================================================
# OPERATING SYSTEM INFORMATION
# ================================================================

get_os_info() {

    if [[ -r /etc/os-release ]]; then

        awk -F= '
            $1 == "PRETTY_NAME" {

                value = substr($0, index($0, "=") + 1)

                if (value ~ /^".*"$/ || value ~ /^\047.*\047$/) {
                    value = substr(value, 2, length(value) - 2)
                }

                print value

                found = 1

                exit
            }

            END {
                if (!found) {
                    print "Unknown Linux Distribution"
                }
            }
        ' /etc/os-release

    else

        printf 'Unknown Linux Distribution\n'

    fi
}

# ================================================================
# CPU MONITORING
# ================================================================

read_cpu_stats() {

    awk '
        /^cpu / {

            total = 0

            for (i = 2; i <= 9; i++) {
                total += $i
            }

            idle = $5 + $6

            printf "%.0f %.0f\n", total, idle

            exit
        }
    ' /proc/stat
}

get_cpu_usage() {

    local first
    local second

    local total1
    local idle1

    local total2
    local idle2

    first=$(read_cpu_stats)

    sleep 0.25

    second=$(read_cpu_stats)

    read -r total1 idle1 <<< "$first"
    read -r total2 idle2 <<< "$second"

    awk \
        -v t1="$total1" \
        -v i1="$idle1" \
        -v t2="$total2" \
        -v i2="$idle2" '

        BEGIN {

            dt = t2 - t1
            di = i2 - i1

            if (dt <= 0) {
                print "Unavailable"
                exit
            }

            usage = 100 * (dt - di) / dt

            if (usage < 0) usage = 0
            if (usage > 100) usage = 100

            printf "%.1f%%", usage
        }
    '
}

# ================================================================
# MEMORY MONITORING
# ================================================================

get_memory_usage() {

    awk '

        /^MemTotal:/ {
            total = $2
        }

        /^MemAvailable:/ {
            available = $2
        }

        END {

            if (total <= 0) {
                print "Unavailable"
                exit
            }

            used = total - available

            percentage = (used / total) * 100

            printf "%.1f%% (%d/%d MB)", \
                percentage, \
                used / 1024, \
                total / 1024
        }

    ' /proc/meminfo
}

get_swap_usage() {

    awk '

        /^SwapTotal:/ {
            total = $2
        }

        /^SwapFree:/ {
            free = $2
        }

        END {

            if (total == 0) {
                print "Disabled"
                exit
            }

            used = total - free

            percentage = (used / total) * 100

            printf "%.1f%% (%d/%d MB)", \
                percentage, \
                used / 1024, \
                total / 1024
        }

    ' /proc/meminfo
}

# ================================================================
# DISK MONITORING
# ================================================================

get_disk_usage() {

    df -hP / 2>/dev/null |
        awk '

            NR == 2 {

                printf "%s used / %s total (%s)", \
                    $3, $2, $5

            }

        '
}

# ================================================================
# SYSTEM INFORMATION
# ================================================================

show_system_info() {

    section "01. SYSTEM INFORMATION" "$CYAN"

    info "Hostname:" "$(hostname 2>/dev/null || echo Unknown)"

    info "Operating System:" "$(get_os_info)"

    info "Kernel:" "$(uname -r)"

    info "Architecture:" "$(uname -m)"

    info "Uptime:" "$(uptime -p 2>/dev/null || echo Unknown)"

    local load

    load=$(awk '{print $1 " / " $2 " / " $3}' /proc/loadavg)

    info "Load Average:" "$load"

    section_end "$CYAN"
}

# ================================================================
# RESOURCE MONITORING
# ================================================================

show_resource_usage() {

    section "02. SYSTEM RESOURCE MONITORING" "$BLUE"

    info "CPU Usage:" "$(get_cpu_usage)" "$GREEN"

    info "RAM Usage:" "$(get_memory_usage)" "$GREEN"

    info "Swap Usage:" "$(get_swap_usage)" "$GREEN"

    info "Root Disk Usage:" "$(get_disk_usage)" "$GREEN"

    section_end "$BLUE"
}

# ================================================================
# SERVICE MONITORING
# ================================================================

check_service() {

    local service="$1"

    command -v systemctl >/dev/null 2>&1 || return 1

    systemctl is-active --quiet "$service" 2>/dev/null
}

show_security_services() {

    section "03. SECURITY SERVICES" "$MAGENTA"

    local service

    for service in ufw fail2ban apparmor; do

        if check_service "$service"; then

            status_line "$service" "active"

        else

            status_line "$service" "inactive"

        fi

    done

    if check_service ssh || check_service sshd; then

        status_line "SSH / SSHD" "active"

    else

        status_line "SSH / SSHD" "inactive"

    fi

    section_end "$MAGENTA"
}

# ================================================================
# FAIL2BAN MONITORING
# ================================================================

show_fail2ban() {

    section "04. FAIL2BAN SECURITY MONITORING" "$RED"

    if ! command -v fail2ban-client >/dev/null 2>&1; then

        warning "Fail2ban is not installed."

        section_end "$RED"

        return
    fi

    if ! check_service fail2ban; then

        warning "Fail2ban service is not active."

        section_end "$RED"

        return
    fi

    local jail_output

    jail_output=$(run_priv fail2ban-client status 2>/dev/null || true)

    if [[ -z "$jail_output" ]]; then

        warning "Unable to retrieve Fail2ban status."

        section_end "$RED"

        return
    fi

    local jails

    jails=$(printf '%s\n' "$jail_output" |
        sed -n 's/.*Jail list:[[:space:]]*//p' |
        tr ',' ' ')

    if [[ -z "${jails//[[:space:]]/}" ]]; then

        info "Jails:" "None detected" "$YELLOW"

        section_end "$RED"

        return
    fi

    info "Jail List:" "$jails" "$GREEN"

    local jail
    local jail_status

    local currently_failed
    local total_failed

    local currently_banned
    local total_banned

    local banned_ips

    for jail in $jails; do

        jail_status=$(run_priv fail2ban-client status "$jail" 2>/dev/null || true)

        [[ -z "$jail_status" ]] && continue

        currently_failed=$(printf '%s\n' "$jail_status" |
            awk -F: '/Currently failed:/ {
                gsub(/[[:space:]]/, "", $2)
                print $2
            }')

        total_failed=$(printf '%s\n' "$jail_status" |
            awk -F: '/Total failed:/ {
                gsub(/[[:space:]]/, "", $2)
                print $2
            }')

        currently_banned=$(printf '%s\n' "$jail_status" |
            awk -F: '/Currently banned:/ {
                gsub(/[[:space:]]/, "", $2)
                print $2
            }')

        total_banned=$(printf '%s\n' "$jail_status" |
            awk -F: '/Total banned:/ {
                gsub(/[[:space:]]/, "", $2)
                print $2
            }')

        banned_ips=$(printf '%s\n' "$jail_status" |
            sed -n 's/.*Banned IP list:[[:space:]]*//p' |
            head -n 1)

        printf '\n'

        c "$YELLOW" "  Jail: $jail"

        printf '\n'

        info "Currently Failed:" "${currently_failed:-0}"

        info "Total Failed:" "${total_failed:-0}"

        info "Currently Banned:" "${currently_banned:-0}" "$RED"

        info "Total Banned:" "${total_banned:-0}"

        if [[ -n "${banned_ips//[[:space:]]/}" ]]; then

            local -a ip_array=()

            read -r -a ip_array <<< "$banned_ips"

            local ip_count=${#ip_array[@]}

            local i

            printf "  %-24s : " "Banned IPs"

            for ((i = 0; i < ip_count && i < MAX_BANNED_IPS; i++)); do

                if ((i > 0)); then
                    printf ", "
                fi

                c "$RED" "${ip_array[$i]}"

            done

            printf '\n'

            if ((ip_count > MAX_BANNED_IPS)); then

                info "Additional IPs:" \
                    "$((ip_count - MAX_BANNED_IPS)) more"

            fi

        else

            info "Banned IPs:" "None"

        fi

    done

    section_end "$RED"
}

# ================================================================
# NETWORK SOCKET MONITORING
# ================================================================

show_network_sockets() {

    section "05. NETWORK LISTENING SOCKETS" "$CYAN"

    if ! command -v ss >/dev/null 2>&1; then

        warning "ss command is unavailable."

        section_end "$CYAN"

        return
    fi

    local sockets

    sockets=$(run_priv ss -H -lntup 2>/dev/null || true)

    if [[ -z "$sockets" ]]; then

        info "Listening Sockets:" "None detected"

        section_end "$CYAN"

        return
    fi

    printf '\n'

    printf '  %-8s %-24s %-24s %s\n' \
        "PROTO" \
        "LOCAL ADDRESS" \
        "PEER ADDRESS" \
        "PROCESS"

    printf '  %-8s %-24s %-24s %s\n' \
        "--------" \
        "------------------------" \
        "------------------------" \
        "--------------------"

    local count=0

    local proto
    local state
    local recvq
    local sendq

    local local_addr
    local peer_addr
    local process

    while IFS= read -r socket; do

        [[ -z "$socket" ]] && continue

        # ss -H -lntup column structure:
        #
        # Netid State Recv-Q Send-Q Local Peer Process

        read -r \
            proto \
            state \
            recvq \
            sendq \
            local_addr \
            peer_addr \
            process <<< "$socket"

        printf '  %-8s %-24s %-24s %s\n' \
            "$proto" \
            "$local_addr" \
            "$peer_addr" \
            "${process:--}"

        ((count++))

        if ((count >= MAX_SOCKETS)); then
            break
        fi

    done <<< "$sockets"

    local total

    total=$(printf '%s\n' "$sockets" |
        awk 'NF {count++} END {print count+0}')

    if ((total > MAX_SOCKETS)); then

        warning "$((total - MAX_SOCKETS)) additional sockets not displayed."

    fi

    section_end "$CYAN"
}

# ================================================================
# FIREWALL EVENT MONITORING
# ================================================================

show_firewall_events() {

    section "06. FIREWALL SECURITY EVENTS" "$YELLOW"

    local logs=""
    local source=""

    # ------------------------------------------------
    # UFW LOG FILE
    # ------------------------------------------------

    if [[ -r /var/log/ufw.log ]]; then

        logs=$(tail -n 500 /var/log/ufw.log 2>/dev/null |
            grep -E 'UFW BLOCK|UFW REJECT' |
            tail -n "$MAX_FIREWALL_EVENTS" || true)

        source="/var/log/ufw.log"

    # ------------------------------------------------
    # SYSTEMD JOURNAL FALLBACK
    # ------------------------------------------------

    elif command -v journalctl >/dev/null 2>&1; then

        logs=$(run_priv journalctl \
            -k \
            --since "24 hours ago" \
            --no-pager \
            -n 500 2>/dev/null |
            grep -E 'UFW BLOCK|UFW REJECT' |
            tail -n "$MAX_FIREWALL_EVENTS" || true)

        source="systemd journal"

    fi

    if [[ -z "$logs" ]]; then

        info "Firewall Events:" "No recent BLOCK/REJECT events found"

        section_end "$YELLOW"

        return
    fi

    info "Log Source:" "$source"

    printf '\n'

    while IFS= read -r entry; do

        [[ -z "$entry" ]] && continue

        local timestamp
        local src
        local dst
        local proto

        timestamp=$(printf '%s\n' "$entry" |
            awk '{print $1, $2, $3}')

        src=$(printf '%s\n' "$entry" |
            grep -oE 'SRC=[^ ]+' |
            head -n 1 |
            cut -d= -f2)

        dst=$(printf '%s\n' "$entry" |
            grep -oE 'DST=[^ ]+' |
            head -n 1 |
            cut -d= -f2)

        proto=$(printf '%s\n' "$entry" |
            grep -oE 'PROTO=[^ ]+' |
            head -n 1 |
            cut -d= -f2)

        printf '  '

        c "$GRAY" "$timestamp"

        printf '  SRC: '

        c "$RED" "${src:-Unknown}"

        printf '  DST: '

        c "$WHITE" "${dst:-Unknown}"

        printf '  PROTO: '

        c "$YELLOW" "${proto:-Unknown}"

        printf '\n'

    done <<< "$logs"

    section_end "$YELLOW"
}

# ================================================================
# APPARMOR MONITORING
# ================================================================

show_apparmor_status() {

    section "07. APPARMOR PROFILE STATUS" "$MAGENTA"

    if ! command -v aa-status >/dev/null 2>&1; then

        info "AppArmor:" "aa-status unavailable" "$YELLOW"

        section_end "$MAGENTA"

        return
    fi

    local aa_output

    aa_output=$(run_priv aa-status 2>/dev/null || true)

    if [[ -z "$aa_output" ]]; then

        warning "Unable to retrieve AppArmor profile status."

        section_end "$MAGENTA"

        return
    fi

    local enforce
    local complain
    local unconfined

    enforce=$(printf '%s\n' "$aa_output" |
        awk '/profiles are in enforce mode/ {
            print $1
            exit
        }')

    complain=$(printf '%s\n' "$aa_output" |
        awk '/profiles are in complain mode/ {
            print $1
            exit
        }')

    unconfined=$(printf '%s\n' "$aa_output" |
        awk '/processes are unconfined/ {
            print $1
            exit
        }')

    info "Enforce Profiles:" "${enforce:-Unknown}" "$GREEN"

    info "Complain Profiles:" "${complain:-Unknown}" "$YELLOW"

    info "Unconfined Processes:" "${unconfined:-Unknown}"

    section_end "$MAGENTA"
}

# ================================================================
# KERNEL SECURITY
# ================================================================

show_kernel_security() {

    section "08. KERNEL SECURITY STATUS" "$BLUE"

    # ------------------------------------------------
    # KERNEL LOCKDOWN
    # ------------------------------------------------

    if [[ -r /sys/kernel/security/lockdown ]]; then

        local lockdown_raw
        local lockdown

        lockdown_raw=$(cat /sys/kernel/security/lockdown 2>/dev/null || true)

        if [[ "$lockdown_raw" =~ \[([^]]+)\] ]]; then

            lockdown="${BASH_REMATCH[1]}"

        else

            lockdown="Unknown"

        fi

        info "Kernel Lockdown:" "$lockdown"

    else

        info "Kernel Lockdown:" "Interface unavailable" "$YELLOW"

    fi

    # ------------------------------------------------
    # SELINUX
    # ------------------------------------------------

    if command -v getenforce >/dev/null 2>&1; then

        local selinux_status

        selinux_status=$(getenforce 2>/dev/null || echo Unknown)

        case "$selinux_status" in

            Enforcing)
                status_line "SELinux:" "enforcing"
                ;;

            Permissive)
                status_line "SELinux:" "inactive"
                ;;

            Disabled)
                status_line "SELinux:" "disabled"
                ;;

            *)
                status_line "SELinux:" "$selinux_status"
                ;;

        esac

    else

        info "SELinux:" "Not installed"

    fi

    # ------------------------------------------------
    # ASLR
    # ------------------------------------------------

    if [[ -r /proc/sys/kernel/randomize_va_space ]]; then

        local aslr

        aslr=$(cat /proc/sys/kernel/randomize_va_space)

        case "$aslr" in

            0)
                status_line "ASLR:" "disabled-protection"
                ;;

            1)
                status_line "ASLR:" "enabled (partial)"
                ;;

            2)
                status_line "ASLR:" "full"
                ;;

            *)
                status_line "ASLR:" "Unknown ($aslr)"
                ;;

        esac

    else

        info "ASLR:" "Unavailable"

    fi

    section_end "$BLUE"
}

# ================================================================
# SECURITY SUMMARY
# ================================================================

show_security_summary() {

    section "09. SECURITY SUMMARY" "$GREEN"

    local firewall="inactive"
    local fail2ban="inactive"
    local apparmor="inactive"

    check_service ufw && firewall="active"

    check_service fail2ban && fail2ban="active"

    check_service apparmor && apparmor="active"

    status_line "Firewall:" "$firewall"

    status_line "Fail2ban:" "$fail2ban"

    status_line "AppArmor Service:" "$apparmor"

    if [[ "$PRIVILEGED" == true ]]; then

        status_line "Privilege Access:" "available"

    else

        status_line "Privilege Access:" "limited"

    fi

    section_end "$GREEN"
}

# ================================================================
# DASHBOARD HEADER
# ================================================================

show_header() {

    if [[ -t 1 ]]; then
        clear 2>/dev/null || true
    fi

    printf '\n'

    c "$CYAN" "  ███████╗███████╗██████╗ ██╗  ██╗"
    printf '\n'

    c "$CYAN" "  ██╔════╝██╔════╝██╔══██╗██║  ██║"
    printf '\n'

    c "$CYAN" "  ███████╗█████╗  ██████╔╝███████║"
    printf '\n'

    c "$CYAN" "  ╚════██║██╔══╝  ██╔═══╝ ██╔══██║"
    printf '\n'

    c "$CYAN" "  ███████║███████╗██║     ██║  ██║"
    printf '\n'

    c "$CYAN" "  ╚══════╝╚══════╝╚═╝     ╚═╝  ╚═╝"

    printf '\n\n'

    c "$MAGENTA" "  CYBER-DEFENSE OPERATIONS CENTER"

    printf '\n'

    c "$GRAY" "  Linux Security Monitoring Framework"

    printf '\n'

    line

    info "Application:" "$APP_NAME"

    info "Version:" "$VERSION"

    info "Operator:" "$(whoami 2>/dev/null || echo Unknown)"

    info "Timestamp:" "$(date '+%Y-%m-%d %H:%M:%S')"

    line
}

# ================================================================
# DASHBOARD
# ================================================================

run_dashboard() {

    show_header

    show_system_info

    show_resource_usage

    show_security_services

    show_fail2ban

    show_network_sockets

    show_firewall_events

    show_apparmor_status

    show_kernel_security

    show_security_summary

    printf '\n'

    line

    c "$GREEN" "  [SEC-STATUS] Monitoring cycle completed."

    printf '\n'

    if [[ "$WATCH_MODE" == true ]]; then

        c "$GRAY" "  Refresh interval: ${REFRESH_INTERVAL}s | Press CTRL+C to exit."

        printf '\n'

    fi

    line
}

# ================================================================
# HELP
# ================================================================

show_help() {

    cat <<EOF

SEPHIROTH CYBER-DEFENSE OPERATIONS CENTER

sec-status v${VERSION}

Usage:

    sec-status [OPTIONS]

Options:

    --watch              Enable continuous monitoring
    --interval N         Set refresh interval in seconds
    --no-color           Disable terminal colors
    --version            Display version
    --help               Display help

Examples:

    sec-status

    sec-status --watch

    sec-status --watch --interval 10

    sec-status --no-color

EOF
}

# ================================================================
# ARGUMENT PARSER
# ================================================================

parse_arguments() {

    while (($# > 0)); do

        case "$1" in

            --watch)

                WATCH_MODE=true

                shift

                ;;

            --interval)

                if [[ $# -lt 2 || ! "$2" =~ ^[0-9]+$ ]]; then

                    error "Invalid interval. Use a positive integer."

                    exit 1

                fi

                if ((10#$2 < 1)); then

                    error "Interval must be greater than zero."

                    exit 1

                fi

                REFRESH_INTERVAL=$((10#$2))

                shift 2

                ;;

            --no-color)

                COLOR_ENABLED=false

                RED=''
                GREEN=''
                YELLOW=''
                BLUE=''
                CYAN=''
                MAGENTA=''
                WHITE=''
                GRAY=''
                RESET=''

                shift

                ;;

            --version)

                printf '%s %s\n' "$APP_NAME" "$VERSION"

                exit 0

                ;;

            --help)

                show_help

                exit 0

                ;;

            *)

                error "Unknown option: $1"

                show_help

                exit 1

                ;;

        esac

    done
}

# ================================================================
# SIGNAL HANDLING
# ================================================================

handle_exit() {

    printf '\n\n'

    c "$YELLOW" "  [SEC-STATUS] Monitoring stopped."

    printf '\n'

    exit 0
}

trap handle_exit INT TERM

# ================================================================
# MAIN
# ================================================================

main() {

    parse_arguments "$@"

    check_dependencies

    init_privileges

    if [[ "$WATCH_MODE" == true ]]; then

        while true; do

            run_dashboard

            sleep "$REFRESH_INTERVAL"

        done

    else

        run_dashboard

    fi
}

main "$@"
