#!/usr/bin/env bash
# ================================================================
#
#       SEPHIROTH CYBER-DEFENSE OPERATIONS CENTER
#
#       installer.sh — sec-status package installer
#
#       Installs, upgrades, verifies and removes sec-status
#       on systemd-based Linux distributions.
#
#       Author: Ata Eskandarifar (sephiroth)
#       License: MIT
#
# ================================================================

set -Eeuo pipefail

# ================================================================
# METADATA
# ================================================================

readonly APP_NAME="sec-status"
readonly INSTALLER_VERSION="1.0.0"

# ================================================================
# DEFAULTS (overridable by flags)
# ================================================================

PREFIX="/usr/local"
BIN_DIR=""
TARGET=""
DOC_DIR=""
CONFIG_DIR="/etc/sec-status"
LOG_DIR="/var/log/sec-status"
SUDOERS_FILE="/etc/sudoers.d/sec-status"

SRC_DIR=""
SRC_FILE=""
README_FILE=""

ACTION="install"
FORCE=false
WITH_SUDOERS=true
WITH_LOGDIR=true
WITH_DOCS=true
DRY_RUN=false
TUNE_PAIRS=()

# ================================================================
# COLORS
# ================================================================

if [[ ! -t 1 || -n "${NO_COLOR:-}" ]]; then
    RED=''; GREEN=''; YELLOW=''; BLUE=''; CYAN=''; MAGENTA=''; WHITE=''; GRAY=''; RESET=''
else
    RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'
    BLUE='\033[0;34m'; CYAN='\033[0;36m'; MAGENTA='\033[0;35m'
    WHITE='\033[1;37m'; GRAY='\033[0;90m'; RESET='\033[0m'
fi

# ================================================================
# OUTPUT HELPERS
# ================================================================

c() { local color="$1"; shift; printf '%b%s%b' "$color" "$*" "$RESET"; }

line() { printf '%b\n' "${GRAY}----------------------------------------------------------------${RESET}"; }

section() {
    printf '\n'
    c "$CYAN" "  [ $1 ]"
    printf '\n'
    line
}

step()  { printf '  %-26s : ' "$1"; }
ok()    { c "$GREEN"  "$*"; printf '\n'; }
warn()  { c "$YELLOW" "$*"; printf '\n'; }
fail()  { c "$RED"    "$*"; printf '\n'; }
note()  { c "$GRAY"   "$*"; printf '\n'; }

die() {
    printf '\n'
    c "$RED" "  [ERROR] $*"
    printf '\n\n'
    exit 1
}

on_error() {
    local code=$?
    printf '\n'
    c "$RED" "  [ERROR] Installation aborted at line $1 (exit $code)."
    printf '\n'
    c "$YELLOW" "  Review the step above that failed. Re-running is safe (idempotent)."
    printf '\n\n'
    exit "$code"
}

trap 'on_error $LINENO' ERR

# ================================================================
# HELP
# ================================================================

show_help() {
    cat <<EOF

SEPHIROTH CYBER-DEFENSE OPERATIONS CENTER
installer.sh v${INSTALLER_VERSION}

Usage:
    sudo ./installer.sh [ACTION] [OPTIONS]

Actions:
    install              Install or upgrade ${APP_NAME} (default)
    upgrade              Same as install, but requires an existing installation
    uninstall            Remove ${APP_NAME} and its sudoers rule
    status               Show what is currently installed
    verify               Run post-install health checks
    help                 Show this help

Options:
    --prefix DIR         Install prefix (default: /usr/local)
    --no-sudoers         Do not create ${SUDOERS_FILE}
    --no-logdir          Do not create ${LOG_DIR}
    --no-docs            Do not install documentation
    --tune KEY=VALUE     Patch a tuning variable in the installed copy
                         Keys: MAX_BANNED_IPS MAX_SOCKETS
                               MAX_FIREWALL_EVENTS REFRESH_INTERVAL
                         Repeatable. Example:
                           --tune MAX_SOCKETS=25 --tune MAX_FIREWALL_EVENTS=20
    --force              Overwrite even if the target is not a ${APP_NAME} script
    --dry-run            Print what would happen, change nothing
    --no-color           Disable ANSI colours
    --version            Print installer version
    --help               Show this help

Examples:
    sudo ./installer.sh
    sudo ./installer.sh install --tune MAX_SOCKETS=25
    sudo ./installer.sh upgrade
    sudo ./installer.sh status
    sudo ./installer.sh uninstall

EOF
}

# ================================================================
# ARGUMENT PARSER
# ================================================================

parse_arguments() {
    local tune_seen=false

    while (($# > 0)); do
        case "$1" in
            install|upgrade|uninstall|status|verify|help)
                ACTION="$1"; shift ;;

            --prefix)
                [[ $# -ge 2 ]] || die "--prefix requires a directory argument."
                PREFIX="$2"; shift 2 ;;

            --no-sudoers) WITH_SUDOERS=false; shift ;;
            --no-logdir)  WITH_LOGDIR=false;  shift ;;
            --no-docs)    WITH_DOCS=false;    shift ;;
            --force)      FORCE=true;         shift ;;
            --dry-run)    DRY_RUN=true;       shift ;;

            --tune)
                [[ $# -ge 2 ]] || die "--tune requires KEY=VALUE."
                TUNE_PAIRS+=("$2"); tune_seen=true; shift 2 ;;

            --no-color)
                RED=''; GREEN=''; YELLOW=''; BLUE=''; CYAN=''
                MAGENTA=''; WHITE=''; GRAY=''; RESET=''
                shift ;;

            --version)
                printf '%s installer %s\n' "$APP_NAME" "$INSTALLER_VERSION"
                exit 0 ;;

            --help|-h)
                show_help; exit 0 ;;

            *)
                die "Unknown option: $1  (try --help)" ;;
        esac
    done

    # --tune only makes sense for install/upgrade
    if [[ "$tune_seen" == true && "$ACTION" != "install" && "$ACTION" != "upgrade" ]]; then
        die "--tune can only be used with 'install' or 'upgrade'."
    fi

    # Validate every --tune pair up front, before anything is written to disk.
    validate_tuning

    # Normalise prefix (strip trailing slash)
    PREFIX="${PREFIX%/}"
    [[ -n "$PREFIX" ]] || die "--prefix cannot be empty."

    BIN_DIR="$PREFIX/bin"
    TARGET="$BIN_DIR/$APP_NAME"
    DOC_DIR="$PREFIX/share/doc/$APP_NAME"
}

# ================================================================
# ENVIRONMENT CHECKS
# ================================================================

require_root() {
    if [[ "$EUID" -ne 0 ]]; then
        die "This action requires root. Re-run with:  sudo $0 $ACTION"
    fi
}

require_not_root_for_status() {
    : # status/verify are readable by anyone
}

detect_source() {
    SRC_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

    local candidate
    for candidate in \
        "$SRC_DIR/sec-status.sh" \
        "$SRC_DIR/sec-status" \
        "$SRC_DIR/bin/sec-status.sh"
    do
        if [[ -f "$candidate" ]]; then
            SRC_FILE="$candidate"
            break
        fi
    done

    [[ -n "$SRC_FILE" ]] || die "Cannot find sec-status.sh next to this installer (looked in $SRC_DIR)."

    if [[ -f "$SRC_DIR/README.md" && -s "$SRC_DIR/README.md" ]]; then
        README_FILE="$SRC_DIR/README.md"
    fi
}

check_bash_syntax() {
    step "Syntax check"
    if bash -n "$SRC_FILE" 2>/dev/null; then
        ok "passed"
    else
        fail "FAILED"
        bash -n "$SRC_FILE" || true
        die "$SRC_FILE has a syntax error. Refusing to install."
    fi
}

check_runtime_deps() {
    step "Runtime dependencies"

    local required=(awk sed grep date sleep df hostname uname tail head cut tr)
    local missing=()
    local cmd

    for cmd in "${required[@]}"; do
        command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
    done

    if ((${#missing[@]} > 0)); then
        fail "missing: ${missing[*]}"
        die "Install coreutils/gawk/sed/grep first."
    fi
    ok "all present"

    # Optional tools — informational only
    local optional=(systemctl fail2ban-client ss journalctl aa-status getenforce sudo)
    local absent=()
    for cmd in "${optional[@]}"; do
        command -v "$cmd" >/dev/null 2>&1 || absent+=("$cmd")
    done

    if ((${#absent[@]} > 0)); then
        step "Optional tools missing"
        warn "${absent[*]}"
        note "  Sections relying on them will report 'unavailable'."
    else
        step "Optional tools"
        ok "all present"
    fi
}

# ================================================================
# SAFETY: is the target really ours?
# ================================================================

target_is_ours() {
    [[ -f "$TARGET" ]] || return 1
    grep -q 'APP_NAME="sec-status"' "$TARGET" 2>/dev/null
}

# Runs the installed script, tolerating noexec mounts and missing
# execute bits by falling back to an explicit interpreter.
run_target() {
    local out
    if out="$("$TARGET" "$@" 2>/dev/null)"; then
        printf '%s' "$out"
        return 0
    fi
    bash "$TARGET" "$@" 2>/dev/null
}

# ================================================================
# INSTALL STEPS
# ================================================================

create_dirs() {
    step "Create directories"
    local d
    for d in "$BIN_DIR"; do
        if [[ -d "$d" ]]; then
            note "exists: $d"
        elif [[ "$DRY_RUN" == true ]]; then
            note "[DRY] would create $d"
        else
            mkdir -p "$d"
            note "created: $d"
        fi
    done
}

run() {
    if [[ "$DRY_RUN" == true ]]; then
        printf '%b[DRY] %s%b\n' "$GRAY" "$*" "$RESET"
    else
        "$@"
    fi
}

backup_existing() {
    if [[ -f "$TARGET" ]]; then
        local stamp backup
        stamp="$(date +%Y%m%d-%H%M%S)"
        backup="${TARGET}.bak.${stamp}"
        step "Backup existing"
        run cp -p "$TARGET" "$backup"
        note "saved: $backup"
    fi
}

install_binary() {
    step "Install binary"

    if [[ -f "$TARGET" ]] && ! target_is_ours && [[ "$FORCE" != true ]]; then
        fail "target exists and is not $APP_NAME"
        die "$TARGET is occupied by another program. Use --force to overwrite."
    fi

    if [[ "$EUID" -eq 0 ]]; then
        run install -m 0755 -o root -g root "$SRC_FILE" "$TARGET"
    else
        run install -m 0755 "$SRC_FILE" "$TARGET"
    fi
    ok "$TARGET"
}

validate_tuning() {
    ((${#TUNE_PAIRS[@]} > 0)) || return 0

    local pair key value
    local allowed_re='^(MAX_BANNED_IPS|MAX_SOCKETS|MAX_FIREWALL_EVENTS|REFRESH_INTERVAL)$'

    for pair in "${TUNE_PAIRS[@]}"; do
        [[ "$pair" == *=* ]] || die "Malformed --tune value: $pair (expected KEY=VALUE)"
        key="${pair%%=*}"
        value="${pair#*=}"
        [[ "$key" =~ $allowed_re ]] || die "Unknown tuning key: $key"
        [[ "$value" =~ ^[0-9]+$ ]] || die "Tuning value for $key must be a positive integer."
        (( 10#$value >= 1 )) || die "Tuning value for $key must be >= 1."
    done
}

apply_tuning() {
    ((${#TUNE_PAIRS[@]} > 0)) || return 0

    section "TUNING"

    local pair key value
    local allowed_re='^(MAX_BANNED_IPS|MAX_SOCKETS|MAX_FIREWALL_EVENTS|REFRESH_INTERVAL)$'

    for pair in "${TUNE_PAIRS[@]}"; do
        key="${pair%%=*}"
        value="${pair#*=}"

        [[ "$pair" == *=* ]] || die "Malformed --tune value: $pair (expected KEY=VALUE)"
        [[ "$key" =~ $allowed_re ]] || die "Unknown tuning key: $key"
        [[ "$value" =~ ^[0-9]+$ ]] || die "Tuning value for $key must be a positive integer."
        (( 10#$value >= 1 )) || die "Tuning value for $key must be >= 1."

        step "$key"

        if [[ "$DRY_RUN" == true ]]; then
            note "[DRY] would set to $value"
            continue
        fi

        if grep -qE "^${key}=[0-9]+" "$TARGET"; then
            sed -i -E "s|^${key}=[0-9]+|${key}=${value}|" "$TARGET"
            ok "$value"
        else
            warn "variable not found — skipped"
        fi
    done

    # Re-validate after patching
    bash -n "$TARGET" || die "Tuning produced an invalid script. Reinstall to recover."
}

install_docs() {
    [[ "$WITH_DOCS" == true ]] || return 0

    section "DOCUMENTATION"

    if [[ -z "$README_FILE" ]]; then
        step "README.md"
        warn "not found or empty — skipped"
        note "  Place a non-empty README.md beside installer.sh to include it."
        return 0
    fi

    step "Install README"
    run mkdir -p "$DOC_DIR" 2>/dev/null || true
    if [[ "$EUID" -eq 0 ]]; then
        run install -m 0644 -o root -g root "$README_FILE" "$DOC_DIR/README.md"
    else
        run install -m 0644 "$README_FILE" "$DOC_DIR/README.md"
    fi
    ok "$DOC_DIR/README.md"
}

create_logdir() {
    [[ "$WITH_LOGDIR" == true ]] || return 0

    section "LOG DIRECTORY"

    step "Create $LOG_DIR"

    if [[ -d "$LOG_DIR" ]]; then
        note "exists"
        return 0
    fi

    if [[ "$DRY_RUN" == true ]]; then
        note "[DRY] would create $LOG_DIR"
        return 0
    fi

    if mkdir -p "$LOG_DIR" 2>/dev/null; then
        chmod 0750 "$LOG_DIR" 2>/dev/null || true
        chown root:adm "$LOG_DIR" 2>/dev/null || chown root:root "$LOG_DIR" 2>/dev/null || true
        ok "ready"
    else
        warn "could not create (read-only or permission denied)"
        note "  Non-fatal. Create it later if you want persistent logs."
    fi
}

setup_sudoers() {
    [[ "$WITH_SUDOERS" == true ]] || return 0

    section "SUDOERS ALLOW-LIST"

    if ! command -v visudo >/dev/null 2>&1; then
        step "visudo"
        warn "not available — skipping sudoers rule"
        return 0
    fi

    # Resolve real binary paths so the rule matches what the script calls.
    local -a cmds=()
    local bin path

    for bin in fail2ban-client aa-status ss journalctl tail; do
        path="$(command -v "$bin" 2>/dev/null || true)"
        [[ -n "$path" ]] && cmds+=("$path")
    done

    if ((${#cmds[@]} == 0)); then
        step "Allow-list"
        warn "no target binaries found — skipping"
        return 0
    fi

    local joined
    joined="$(printf '%s, ' "${cmds[@]}")"
    joined="${joined%, }"

    step "Write $SUDOERS_FILE"

    if [[ "$DRY_RUN" == true ]]; then
        note "[DRY] would grant NOPASSWD for: $joined"
        return 0
    fi

    local tmp
    tmp="$(mktemp)"
    {
        printf '# Managed by %s installer — do not edit by hand.\n' "$APP_NAME"
        printf '# Grants passwordless execution of read-only monitoring binaries\n'
        printf '# so that "%s --watch" never blocks on a password prompt.\n\n' "$APP_NAME"
        printf 'Cmnd_Alias SEC_STATUS_READ = %s\n\n' "$joined"
        printf 'ALL ALL=(root) NOPASSWD: SEC_STATUS_READ\n'
    } > "$tmp"

    if ! visudo -cf "$tmp" >/dev/null 2>&1; then
        rm -f "$tmp"
        fail "generated rule failed validation"
        warn "sudoers left untouched — run without --no-sudoers to retry, or skip it."
        return 0
    fi

    install -m 0440 -o root -g root "$tmp" "$SUDOERS_FILE"
    rm -f "$tmp"
    ok "installed (validated)"
    note "  Effect: 'sec-status --watch' works without sudo and without prompts."
}

verify_install() {
    section "VERIFICATION"

    local rc=0

    step "Executable"
    if [[ -x "$TARGET" ]]; then ok "yes"; else fail "no"; rc=1; fi

    step "Version"
    local v
    v="$(run_target --version || true)"
    if [[ -n "$v" ]]; then ok "$v"; else fail "script did not run"; rc=1; fi

    step "Help output"
    if [[ -n "$(run_target --help || true)" ]]; then ok "ok"; else fail "failed"; rc=1; fi

    step "In PATH"
    if command -v "$APP_NAME" >/dev/null 2>&1; then
        ok "$(command -v "$APP_NAME")"
    else
        warn "not in \$PATH"
        note "  Add $BIN_DIR to PATH, or call $TARGET directly."
    fi

    step "Sudoers rule"
    if [[ -f "$SUDOERS_FILE" ]]; then
        if visudo -cf "$SUDOERS_FILE" >/dev/null 2>&1; then ok "valid"; else fail "invalid"; rc=1; fi
    else
        note "not installed"
    fi

    step "Log directory"
    if [[ -d "$LOG_DIR" ]]; then ok "$LOG_DIR"; else note "not created"; fi

    return "$rc"
}

# ================================================================
# ACTIONS
# ================================================================

do_install() {
    require_root
    detect_source

    printf '\n'
    c "$CYAN" "  SEPHIROTH CYBER-DEFENSE OPERATIONS CENTER"
    printf '\n'
    c "$GRAY" "  $APP_NAME installer v$INSTALLER_VERSION"
    printf '\n'
    line
    step "Source";  note "$SRC_FILE"
    step "Target";  note "$TARGET"
    step "Mode";    note "$([[ "$DRY_RUN" == true ]] && echo 'DRY RUN' || echo 'live')"
    line

    if [[ "$ACTION" == "upgrade" && ! -f "$TARGET" ]]; then
        die "No existing installation at $TARGET. Use 'install' instead."
    fi

    check_bash_syntax
    check_runtime_deps
    create_dirs
    backup_existing
    install_binary
    apply_tuning
    install_docs
    create_logdir
    setup_sudoers

    if [[ "$DRY_RUN" == true ]]; then
        section "DRY RUN COMPLETE"
        note "  Nothing was changed."
        printf '\n'
        return 0
    fi

    verify_install || true

    section "DONE"
    success_block
}

success_block() {
    printf '  '
    c "$GREEN" "Installation complete."
    printf '\n\n'

    printf '  %-26s : ' "Try it"
    c "$WHITE" "sudo $APP_NAME"
    printf '\n'

    printf '  %-26s : ' "Live monitoring"
    c "$WHITE" "$APP_NAME --watch --interval 10"
    printf '\n'

    printf '  %-26s : ' "Snapshot to file"
    c "$WHITE" "$APP_NAME --no-color > ~/sec-status-\$(date +%F).txt"
    printf '\n'

    printf '  %-26s : ' "Docs"
    c "$WHITE" "$DOC_DIR/README.md"
    printf '\n'

    printf '  %-26s : ' "Remove"
    c "$WHITE" "sudo $0 uninstall"
    printf '\n\n'

    line
    note "  Next: harden UFW logging (ufw logging medium) and fail2ban"
    note "  so sections 04 and 06 have real data to show."
    line
    printf '\n'
}

do_uninstall() {
    require_root

    printf '\n'
    c "$CYAN" "  $APP_NAME uninstaller"
    printf '\n'
    line

    local removed=0

    step "Binary"
    if [[ -f "$TARGET" ]]; then
        if target_is_ours || [[ "$FORCE" == true ]]; then
            run rm -f "$TARGET"
            ok "removed"
            removed=1
        else
            warn "not $APP_NAME — left untouched (use --force)"
        fi
    else
        note "not installed"
    fi

    step "Sudoers rule"
    if [[ -f "$SUDOERS_FILE" ]]; then
        run rm -f "$SUDOERS_FILE"
        ok "removed"
        removed=1
    else
        note "absent"
    fi

    step "Documentation"
    if [[ -d "$DOC_DIR" ]]; then
        run rm -rf "$DOC_DIR"
        ok "removed"
    else
        note "absent"
    fi

    step "Log directory"
    if [[ -d "$LOG_DIR" ]]; then
        if [[ "$FORCE" == true ]]; then
            run rm -rf "$LOG_DIR"
            ok "removed"
        else
            warn "kept (contains your history)"
            note "  Remove manually:  sudo rm -rf $LOG_DIR"
        fi
    else
        note "absent"
    fi

    step "Backups"
    local b
    b=$(compgen -G "${TARGET}.bak.*" 2>/dev/null | wc -l || true)
    if (( b > 0 )); then
        note "$b backup file(s) left in $BIN_DIR"
    else
        note "none"
    fi

    line
    if (( removed )); then
        printf '  '; c "$GREEN" "Uninstalled."; printf '\n'
    else
        printf '  '; c "$YELLOW" "Nothing to remove."; printf '\n'
    fi
    note "  Hardening applied to the system (ufw, fail2ban, sysctl) is NOT reverted."
    printf '\n'
}

do_status() {
    printf '\n'
    c "$CYAN" "  $APP_NAME — installation status"
    printf '\n'
    line

    step "Installed binary"
    if [[ -f "$TARGET" ]]; then
        ok "$TARGET"
        step "  Version"
        note "$(run_target --version || echo 'unreadable')"
        step "  Size / mtime"
        note "$(stat -c '%s bytes, %y' "$TARGET" 2>/dev/null || echo unknown)"
    else
        warn "not installed at $TARGET"
    fi

    step "In PATH"
    if command -v "$APP_NAME" >/dev/null 2>&1; then
        ok "$(command -v "$APP_NAME")"
        local other
        other="$(type -a "$APP_NAME" 2>/dev/null | wc -l)"
        if (( other > 1 )); then
            warn "$other copies in PATH — check for stale versions"
            type -a "$APP_NAME" 2>/dev/null | sed 's/^/      /'
        fi
    else
        note "not found"
    fi

    step "Sudoers rule"
    [[ -f "$SUDOERS_FILE" ]] && ok "$SUDOERS_FILE" || note "absent"

    step "Documentation"
    [[ -f "$DOC_DIR/README.md" ]] && ok "$DOC_DIR/README.md" || note "absent"

    step "Log directory"
    if [[ -d "$LOG_DIR" ]]; then
        local n
        n=$(find "$LOG_DIR" -maxdepth 1 -type f 2>/dev/null | wc -l)
        ok "$LOG_DIR ($n file(s))"
    else
        note "absent"
    fi

    step "Backups"
    local b
    b=$(compgen -G "${TARGET}.bak.*" 2>/dev/null | wc -l || true)
    (( b > 0 )) && note "$b in $BIN_DIR" || note "none"

    line
    printf '\n'
}

do_verify() {
    detect_source 2>/dev/null || true

    if [[ ! -f "$TARGET" ]]; then
        die "Nothing installed at $TARGET. Run 'sudo $0 install' first."
    fi

    verify_install
    local rc=$?

    printf '\n'
    line
    if (( rc == 0 )); then
        printf '  '; c "$GREEN" "All checks passed."; printf '\n'
    else
        printf '  '; c "$RED" "Some checks failed — see above."; printf '\n'
    fi
    line
    printf '\n'
    return "$rc"
}

# ================================================================
# MAIN
# ================================================================

main() {
    parse_arguments "$@"

    case "$ACTION" in
        install|upgrade) do_install ;;
        uninstall)       do_uninstall ;;
        status)          do_status ;;
        verify)          do_verify ;;
        help)            show_help ;;
        *)               die "Unknown action: $ACTION" ;;
    esac
}

main "$@"
