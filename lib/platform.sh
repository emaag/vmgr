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

# Module loaded successfully
return 0
