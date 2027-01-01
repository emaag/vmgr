#!/bin/bash

################################################################################
#
# VIDEO MANAGER ULTIMATE - CONFIGURATION MODULE
#
# This module handles configuration management (save, load, profiles)
#
# Dependencies: core.sh, logging.sh
# Module: config.sh
# Version: 1.12.0
# Date: November 8, 2025
#
################################################################################

# Save current configuration to profile
# Args: $1 - profile name (default: "default")
# Returns: 0 on success
save_config() {
    local profile="${1:-default}"
    local config_file="${CONFIG_FILE%.conf}-${profile}.conf"

    log_verbose "Saving configuration to $config_file"

    cat > "$config_file" << EOF
# Video Manager Ultimate Configuration
# Profile: $profile
# Generated: $(date)

# General Settings
DRY_RUN=$DRY_RUN
VERBOSE=$VERBOSE
INTERACTIVE=$INTERACTIVE

# Granular Controls
INTERACTIVE_CONFIRM=$INTERACTIVE_CONFIRM
SHOW_PREVIEW=$SHOW_PREVIEW
STEP_BY_STEP=$STEP_BY_STEP
SELECTIVE_MODE=$SELECTIVE_MODE
AUTO_SKIP_ERRORS=$AUTO_SKIP_ERRORS
CONFIRM_DESTRUCTIVE=$CONFIRM_DESTRUCTIVE

# Filters
FILTER_BY_SIZE=$FILTER_BY_SIZE
FILTER_MIN_SIZE_MB=$FILTER_MIN_SIZE_MB
FILTER_MAX_SIZE_MB=$FILTER_MAX_SIZE_MB
FILTER_BY_DATE=$FILTER_BY_DATE
FILTER_DAYS_OLD=$FILTER_DAYS_OLD
FILTER_BY_PATTERN=$FILTER_BY_PATTERN
FILTER_PATTERN=${FILTER_PATTERN@Q}

# Processing
MAX_FILES_PER_OPERATION=$MAX_FILES_PER_OPERATION
BATCH_SIZE=$BATCH_SIZE
PAUSE_BETWEEN_BATCHES=$PAUSE_BETWEEN_BATCHES
ENABLE_UNDO=$ENABLE_UNDO

# Rename
RENAME_PATTERN=${RENAME_PATTERN@Q}
NORMALIZE_DATES=$NORMALIZE_DATES
DATE_FORMAT=${DATE_FORMAT@Q}
DATE_FIRST=$DATE_FIRST
TIDY_NAMES=$TIDY_NAMES
STUDIO_ALIASES_FILE=${STUDIO_ALIASES_FILE@Q}

# Catalog
CATALOG_ENABLED=$CATALOG_ENABLED
CATALOG_VIDEOS=$CATALOG_VIDEOS
CATALOG_IMAGES=$CATALOG_IMAGES
CATALOG_AUDIO=$CATALOG_AUDIO
CATALOG_PARALLEL=$CATALOG_PARALLEL
CATALOG_INCLUDE_METADATA=$CATALOG_INCLUDE_METADATA
CATALOG_INCLUDE_HASH=$CATALOG_INCLUDE_HASH

# Junk files
JUNK_EXTENSIONS=${JUNK_EXTENSIONS@Q}
JUNK_NAMES=${JUNK_NAMES@Q}
JUNK_INCLUDE_PARTIAL=$JUNK_INCLUDE_PARTIAL
JUNK_PARTIAL_EXTENSIONS=${JUNK_PARTIAL_EXTENSIONS@Q}

# Cover art
COVER_FILENAMES=${COVER_FILENAMES@Q}
COVER_CASE_INSENSITIVE=$COVER_CASE_INSENSITIVE
COVER_LEAF_ONLY=$COVER_LEAF_ONLY
COVER_REQUIRE_VIDEOS=$COVER_REQUIRE_VIDEOS
COVER_SHOW_PRESENT=$COVER_SHOW_PRESENT
COVER_REPORT_FILE=${COVER_REPORT_FILE@Q}
COVER_FRAME_PERCENT=$COVER_FRAME_PERCENT
COVER_WIDTH=$COVER_WIDTH
COVER_QUALITY=$COVER_QUALITY
COVER_FETCH=${COVER_FETCH@Q}
COVER_BACK_FILENAME=${COVER_BACK_FILENAME@Q}
MOVIE_NAME_PATTERN=${MOVIE_NAME_PATTERN@Q}
HEALTH_MIN_HEIGHT=$HEALTH_MIN_HEIGHT
MUSIC_PATTERN=${MUSIC_PATTERN@Q}
MUSIC_DEST=${MUSIC_DEST@Q}

# Subtitle
WHISPER_MODEL="$WHISPER_MODEL"
SUBTITLE_FORMAT="$SUBTITLE_FORMAT"
SUBTITLE_SUFFIX="$SUBTITLE_SUFFIX"
SUBTITLE_LANGUAGE=${SUBTITLE_LANGUAGE@Q}
SUBTITLE_PARALLEL_JOBS=$SUBTITLE_PARALLEL_JOBS
SUBTITLE_USE_GPU=$SUBTITLE_USE_GPU
SUBTITLE_OPTIMIZE_BATCH=$SUBTITLE_OPTIMIZE_BATCH
SUBTITLE_BACKEND="$SUBTITLE_BACKEND"
SUBTITLE_EXTRACT_AUDIO=$SUBTITLE_EXTRACT_AUDIO
SUBTITLE_VAD_FILTER=$SUBTITLE_VAD_FILTER
SUBTITLE_SENSITIVE=$SUBTITLE_SENSITIVE
SUBTITLE_SPLIT_LINES=$SUBTITLE_SPLIT_LINES
SUBTITLE_MAX_LINE_WIDTH=$SUBTITLE_MAX_LINE_WIDTH
SUBTITLE_MAX_LINE_COUNT=$SUBTITLE_MAX_LINE_COUNT
SUBTITLE_INITIAL_PROMPT=${SUBTITLE_INITIAL_PROMPT@Q}
SUBTITLE_AUTO_PUNCTUATION=$SUBTITLE_AUTO_PUNCTUATION
SUBTITLE_BATCHED=$SUBTITLE_BATCHED
SUBTITLE_TRANSLATE=$SUBTITLE_TRANSLATE
SUBTITLE_LANG_TAG=$SUBTITLE_LANG_TAG
SUBTITLE_TIDY_TIMING=$SUBTITLE_TIDY_TIMING
EOF

    log_success "Configuration saved: $profile"
}

# Load configuration from profile
# Args: $1 - profile name (default: "default")
# Returns: 0 on success, 1 if profile not found
load_config() {
    local profile="${1:-default}"
    local config_file="${CONFIG_FILE%.conf}-${profile}.conf"

    if [[ ! -f "$config_file" ]]; then
        log_warning "Configuration file not found: $config_file"
        return 1
    fi

    log_verbose "Loading configuration from $config_file"

    # Validate file ownership before sourcing (security check)
    local file_owner
    file_owner=$(stat -c '%U' "$config_file" 2>/dev/null || stat -f '%Su' "$config_file" 2>/dev/null)
    # cron does not set USER
    if [[ "$file_owner" != "${USER:-$(id -un)}" ]]; then
        log_error "Config file not owned by current user ($file_owner) - refusing to load: $config_file"
        return 1
    fi

    # A damaged file would be applied only up to the bad line
    if ! "$BASH" -n "$config_file" 2>/dev/null; then
        log_error "Profile '$profile' is damaged and was not loaded. Save it again, or delete: $config_file"
        return 1
    fi

    # Source the configuration file
    source "$config_file"

    log_success "Configuration loaded: $profile"
}

# List available configuration profiles
# Displays all saved configuration profiles with modification dates
list_config_profiles() {
    local config_dir=$(dirname "$CONFIG_FILE")
    local base_name=$(basename "${CONFIG_FILE%.conf}")

    echo -e "${COLOR_BOLD}${COLOR_YELLOW}Available Configuration Profiles:${COLOR_RESET}"
    echo ""

    local count=0
    for config in "$config_dir"/${base_name}-*.conf; do
        if [[ -f "$config" ]]; then
            ((count++))
            local profile=$(basename "$config")
            profile=${profile#${base_name}-}
            profile=${profile%.conf}

            local mod_date=$(date -r "$config" "+%Y-%m-%d %H:%M" 2>/dev/null || stat -f "%Sm" -t "%Y-%m-%d %H:%M" "$config" 2>/dev/null)

            echo -e "  ${COLOR_CYAN}${SYMBOL_BULLET}${COLOR_RESET} ${COLOR_WHITE}$profile${COLOR_RESET}"
            echo -e "    ${COLOR_CYAN}Modified:${COLOR_RESET} $mod_date"
            echo -e "    ${COLOR_CYAN}File:${COLOR_RESET}     $config"
            echo ""
        fi
    done

    if [[ $count -eq 0 ]]; then
        echo -e "  ${COLOR_YELLOW}No saved profiles found${COLOR_RESET}"
        echo ""
    fi
}

# Delete configuration profile
# Args: $1 - profile name
# Returns: 0 on success, 1 if profile not found
delete_config_profile() {
    local profile="$1"
    local config_file="${CONFIG_FILE%.conf}-${profile}.conf"

    if [[ ! -f "$config_file" ]]; then
        log_error "Profile not found: $profile"
        return 1
    fi

    rm -f "$config_file"
    log_success "Profile deleted: $profile"
}

# Module loaded successfully
return 0
