#!/bin/bash

################################################################################
#
# VIDEO MANAGER ULTIMATE - PLATFORM MODULE
#
# This module handles platform detection and compatibility functions
# Cross-platform support for Linux, macOS, Windows/WSL
#
# Dependencies: core.sh, logging.sh
# Module: platform.sh
# Version: 1.2.0
# Date: November 8, 2025
#
################################################################################

# Git Bash runs a native Windows jq, which ends lines with CRLF and lets MSYS
# rewrite path-like values. Ask for LF output, keep --arg values as they are and
# convert only file operands.
if [[ "${OSTYPE:-}" == msys* || "${OSTYPE:-}" == cygwin* ]] && command jq -b -n 1 >/dev/null 2>&1; then
    jq() {
        local -a args=()
        local a keep=0
        for a in "$@"; do
            if (( keep > 0 )); then
                keep=$(( keep - 1 ))
            else
                case "$a" in
                    --arg|--argjson)       keep=2 ;;
                    --slurpfile|--rawfile) keep=1 ;;
                    /*) [[ -e "$a" ]] && a=$(cygpath -m "$a") ;;
                esac
            fi
            args+=("$a")
        done
        MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' command jq -b "${args[@]}"
    }
fi

# Detect operating system
# Sets OS_TYPE global variable
# Returns: 0 on success
detect_os() {
    case "$(uname -s)" in
        Linux*)
            if grep -qi microsoft /proc/version 2>/dev/null; then
                OS_TYPE="WSL"
            else
                OS_TYPE="Linux"
            fi
            ;;
        Darwin*)
            OS_TYPE="macOS"
            ;;
        CYGWIN*|MINGW*|MSYS*|MINGW32*|MINGW64*)
            OS_TYPE="Windows"
            ;;
        *)
            OS_TYPE="Unknown"
            ;;
    esac
    export OS_TYPE
}

# Platform-specific stat command for file size
# Args: $1 - file path
# Returns: file size in bytes, or 0 if file doesn't exist
get_file_size_bytes() {
    local file="$1"
    if [[ ! -f "$file" ]]; then
        echo "0"
        return
    fi

    case "$OS_TYPE" in
        macOS)
            stat -f%z "$file" 2>/dev/null || echo "0"
            ;;
        *)
            stat -c%s "$file" 2>/dev/null || echo "0"
            ;;
    esac
}

# Platform-specific hash calculation
# Args: $1 - file path
# Returns: SHA-256 hash of file
calculate_file_hash() {
    local file="$1"

    # Validate input
    if [[ -z "$file" ]]; then
        [[ "$(type -t log_error)" == "function" ]] && log_error "calculate_file_hash: file parameter is required"
        return 1
    fi

    if [[ ! -f "$file" ]]; then
        [[ "$(type -t log_error)" == "function" ]] && log_error "calculate_file_hash: file does not exist: $file"
        return 1
    fi

    case "$OS_TYPE" in
        macOS)
            if command -v shasum &>/dev/null; then
                shasum -a 256 "$file" 2>/dev/null | awk '{print $1}'
            elif command -v openssl &>/dev/null; then
                openssl sha256 "$file" 2>/dev/null | awk '{print $NF}'
            fi
            ;;
        *)
            if command -v sha256sum &>/dev/null; then
                sha256sum "$file" 2>/dev/null | awk '{print $1}'
            elif command -v shasum &>/dev/null; then
                shasum -a 256 "$file" 2>/dev/null | awk '{print $1}'
            fi
            ;;
    esac
}

# Platform-specific numfmt alternative
# Args: $1 - number of bytes
# Returns: formatted byte string (e.g., "1.5GiB")
format_bytes() {
    local bytes="$1"

    # Validate input
    if [[ -z "$bytes" ]]; then
        echo "0B"
        return 0
    fi

    # Ensure bytes is a number
    if ! [[ "$bytes" =~ ^[0-9]+$ ]]; then
        [[ "$(type -t log_error)" == "function" ]] && log_error "format_bytes: invalid number: $bytes"
        echo "0B"
        return 1
    fi

    if command -v numfmt &>/dev/null; then
        numfmt --to=iec-i --suffix=B "$bytes" 2>/dev/null
    else
        # Fallback manual formatting
        if (( bytes < 1024 )); then
            echo "${bytes}B"
        elif (( bytes < 1048576 )); then
            echo "$(( bytes / 1024 ))KiB"
        elif (( bytes < 1073741824 )); then
            echo "$(( bytes / 1048576 ))MiB"
        else
            echo "$(( bytes / 1073741824 ))GiB"
        fi
    fi
}


# Run a command with a time limit, using GNU timeout (or gtimeout on macOS
# with coreutils). Runs the command unlimited if neither is installed.
# Args: $1 - seconds, remaining args - command
run_with_timeout() {
    local seconds="$1"
    shift
    if command -v timeout &>/dev/null; then
        timeout "$seconds" "$@"
    elif command -v gtimeout &>/dev/null; then
        gtimeout "$seconds" "$@"
    else
        "$@"
    fi
}

# Platform-specific sed in-place editing
# Handles the difference between GNU sed (-i) and BSD sed (-i '')
# Args: $1 - file path, $2... - sed expressions
# Example: sed_inplace "$file" 's/old/new/g'
sed_inplace() {
    local file="$1"
    shift

    if [[ ! -f "$file" ]]; then
        [[ "$(type -t log_error)" == "function" ]] && log_error "sed_inplace: file does not exist: $file"
        return 1
    fi

    case "$OS_TYPE" in
        macOS)
            # BSD sed requires '' after -i
            sed -i '' "$@" "$file"
            ;;
        *)
            # GNU sed doesn't need '' after -i
            sed -i "$@" "$file"
            ;;
    esac
}

# Platform-specific sed in-place with backup
# Creates a backup with the specified extension before editing
# Args: $1 - file path, $2 - backup extension (e.g., ".bak"), $3... - sed expressions
# Example: sed_inplace_backup "$file" ".bak" 's/old/new/g'
sed_inplace_backup() {
    local file="$1"
    local backup_ext="$2"
    shift 2

    if [[ ! -f "$file" ]]; then
        [[ "$(type -t log_error)" == "function" ]] && log_error "sed_inplace_backup: file does not exist: $file"
        return 1
    fi

    case "$OS_TYPE" in
        macOS)
            # BSD sed: -i requires extension immediately after
            sed -i"$backup_ext" "$@" "$file"
            ;;
        *)
            # GNU sed: -i can have extension with or without space
            sed -i"$backup_ext" "$@" "$file"
            ;;
    esac
}


# Check for required commands and suggest installation
# Checks for jq, ffprobe, exiftool, etc.
# Returns: 0 if all dependencies met, exits if user declines to continue without deps
check_dependencies() {
    local missing_deps=()

    # Core dependencies
    if ! command -v jq &>/dev/null; then
        missing_deps+=("jq")
    fi

    # Optional but recommended
    if ! command -v ffprobe &>/dev/null; then
        [[ "$(type -t log_warning)" == "function" ]] && log_warning "ffprobe not found - video metadata extraction will be limited"
    fi

    if ! command -v exiftool &>/dev/null && ! command -v identify &>/dev/null; then
        [[ "$(type -t log_warning)" == "function" ]] && log_warning "exiftool or ImageMagick not found - EXIF extraction will be limited"
    fi

    if [[ ${#missing_deps[@]} -gt 0 ]]; then
        echo -e "${COLOR_YELLOW}${SYMBOL_WARN} Missing required dependencies: ${missing_deps[*]}${COLOR_RESET}"
        echo ""
        case "$OS_TYPE" in
            macOS)
                echo "Install with: brew install ${missing_deps[*]}"
                ;;
            Linux|WSL)
                echo "Install with: sudo apt-get install ${missing_deps[*]}"
                ;;
            Windows)
                echo "Install jq from: https://stedolan.github.io/jq/download/"
                ;;
        esac
        echo ""
        if ! ask_yes_no "Continue anyway?"; then
            exit 1
        fi
    fi
}

# ── Online-only files (Dropbox, OneDrive) ────────────────────────────────────
# Such a file has a name and a size but nothing on the disk, and reading any part of it
# downloads it. WSL shows it as a file that takes up no space. Files under a kilobyte are
# never counted: Windows keeps small ones in the directory itself, also with no space used.

INCLUDE_ONLINE_ONLY="${INCLUDE_ONLINE_ONLY:-false}"   # true: read them too (--include-online)
ONLINE_CHECK="${ONLINE_CHECK:-auto}"                  # always/never, for tests
ONLINE_SKIPPED=0; ONLINE_SKIPPED_BYTES=0              # what drop_online_only left out

# Does it make sense to look for them at $1? Only on a Windows drive under WSL: elsewhere
# a file without disk space can be an ordinary sparse file.
_online_check_on() {
    [[ "$INCLUDE_ONLINE_ONLY" == true || "$ONLINE_CHECK" == never ]] && return 1
    [[ "$ONLINE_CHECK" == always ]] && return 0
    [[ "$OS_TYPE" == WSL ]] || return 1
    case "$(stat -f -c %T -- "$1" 2>/dev/null)" in v9fs|*53464846*) return 0 ;; esac
    return 1
}

# Is this one file online-only?
is_online_only() {
    local blocks size
    _online_check_on "$1" || return 1
    read -r blocks size < <(stat -c '%b %s' -- "$1" 2>/dev/null) || return 1
    (( blocks == 0 && size > 1024 ))
}

# Take the online-only files out of the array LOCAL_FILES and say how many there were.
# Args: $1 the folder they are in, $2 what to call them ("video")
drop_online_only() {
    local rec blocks size name f
    local -A online=()
    local -a keep=()
    ONLINE_SKIPPED=0; ONLINE_SKIPPED_BYTES=0
    (( ${#LOCAL_FILES[@]} > 0 )) && _online_check_on "$1" || return 0
    while IFS= read -r -d '' rec; do
        blocks="${rec%% *}"; rec="${rec#* }"; size="${rec%% *}"; name="${rec#* }"
        (( blocks == 0 && size > 1024 )) || continue
        online["$name"]=1
        ONLINE_SKIPPED=$(( ONLINE_SKIPPED + 1 )); ONLINE_SKIPPED_BYTES=$(( ONLINE_SKIPPED_BYTES + size ))
    done < <(printf '%s\0' "${LOCAL_FILES[@]}" | xargs -0 stat --printf '%b %s %n\0' -- 2>/dev/null)
    (( ONLINE_SKIPPED > 0 )) || return 0
    for f in "${LOCAL_FILES[@]}"; do [[ -n "${online["$f"]:-}" ]] || keep+=("$f"); done
    LOCAL_FILES=("${keep[@]}")
    online_only_note "$ONLINE_SKIPPED" "$ONLINE_SKIPPED_BYTES" "${2:-file}"
}

# Args: how many, their size in bytes, what to call them
online_only_note() {
    local how="--include-online reads them too"
    [[ "${INTERACTIVE:-false}" == true ]] && how="Settings > O reads them too"
    log_warning "Left out $1 online-only $3$( (( $1 == 1 )) || echo s) ($(format_bytes "$2")): reading them would download them. $how."
}

# Initialize platform detection on module load
detect_os

# A Windows path as this shell knows it: C:\Users\me -> /mnt/c/Users/me (WSL) or
# /c/Users/me (Git Bash). Quotes around it, as Explorer's "Copy as path" adds, are dropped.
# Anything else is printed unchanged.
convert_to_wsl_path() {
    local p="$1" out="" drive
    [[ "$p" == \"*\" && ${#p} -gt 2 ]] && p="${p:1:${#p}-2}"
    if [[ "$p" =~ ^[A-Za-z]:([\\/]|$) ]]; then
        drive="${p:0:1}"; drive="${drive,,}"
        if command -v wslpath >/dev/null 2>&1; then
            # not for a drive that is not mounted: wslpath refuses it
            out="$(wslpath -u "$p" 2>/dev/null)" || out=""
            [[ "$out" == /* ]] || { out="${p:2}"; out="/mnt/$drive${out//\\//}"; }
        elif command -v cygpath >/dev/null 2>&1; then out="$(cygpath -u "$p" 2>/dev/null)" || out=""; fi
    fi
    printf '%s\n' "${out:-$p}"
}

# The letter of the Windows drive that $1 is on when WSL has not mounted it: its folder is
# then missing, or there but empty. Prints nothing when all is well.
unmounted_windows_drive() {
    [[ "${OS_TYPE:-}" == WSL && "$1" =~ ^/mnt/([a-z])(/|$) ]] || return 0
    local letter="${BASH_REMATCH[1]}"
    grep -q " /mnt/$letter " "${PROC_MOUNTS:-/proc/mounts}" 2>/dev/null && return 0
    [[ -n "$(ls -A "/mnt/$letter" 2>/dev/null)" ]] && return 0      # a folder of its own
    echo "${letter^^}"
}

# Open a file in the program this computer uses for it, or with "folder" as $2 show it in
# its folder. Windows gets the path in a variable, so no name can upset the quoting.
open_on_desktop() {
    local file="$1" win="" do='Invoke-Item -LiteralPath $env:VMGR_OPEN -ErrorAction Stop'
    if command -v powershell.exe >/dev/null 2>&1; then
        if command -v wslpath >/dev/null 2>&1; then win="$(wslpath -w "$file" 2>/dev/null)"
        elif command -v cygpath >/dev/null 2>&1; then win="$(cygpath -w "$file" 2>/dev/null)"; fi
    fi
    if [[ -n "$win" ]]; then
        [[ "${2:-}" == folder ]] && do='Start-Process explorer.exe -ArgumentList ("/select,`"" + $env:VMGR_OPEN + "`"") -ErrorAction Stop'
        VMGR_OPEN="$win" WSLENV="VMGR_OPEN${WSLENV:+:$WSLENV}" \
            powershell.exe -NoProfile -NonInteractive -Command "$do" >/dev/null 2>&1 </dev/null
        return
    fi
    if [[ "$OS_TYPE" == macOS ]]; then
        if [[ "${2:-}" == folder ]]; then open -R "$file"; else open "$file"; fi >/dev/null 2>&1
        return
    fi
    command -v xdg-open >/dev/null 2>&1 || return 1
    [[ "${2:-}" == folder ]] && file="${file%/*}"
    xdg-open "$file" >/dev/null 2>&1 </dev/null &
}

# Module loaded successfully
return 0
