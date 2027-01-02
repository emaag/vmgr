#!/bin/bash

################################################################################
#
# VIDEO MANAGER ULTIMATE - UI MODULE
#
# This module contains all interactive menu displays and handler functions.
# It provides the complete user interface for the video manager.
#
# Author: Created for Eric's Video Management System
# Module: ui.sh
# Version: 1.2.0
# Date: 2025-12-23
#
# Dependencies: ALL modules (core, platform, logging, config, utils,
#               file-ops, duplicates, organize, subtitles, catalog, batch)
#
################################################################################

# Framed header: product name and version, then a status strip with the dry-run
# state and the folder currently selected.
show_header() {
    [[ -n "${UI_BUFFERED:-}" ]] || clear      # ui_draw paints over the old screen
    _ui_measure

    local dry_plain dry_styled folder folder_styled
    if [[ "$DRY_RUN" == true ]]; then
        dry_plain="${UI_DOT_ON} Dry run ON, nothing will be changed"
        dry_styled="${UI_WARN}${dry_plain}${COLOR_RESET}"
    else
        dry_plain="${UI_DOT_OFF} Dry run OFF"
        dry_styled="${UI_DIM}${UI_DOT_OFF} Dry run OFF${COLOR_RESET}"
    fi

    if [[ -n "${TARGET_FOLDER:-}" ]]; then
        _ui_short_path "$TARGET_FOLDER" $(( UI_W - 6 - ${#dry_plain} )) folder
        folder_styled="${COLOR_WHITE}${folder}${COLOR_RESET}"
    else
        folder="no folder selected"
        folder_styled="${UI_DIM}${folder}${COLOR_RESET}"
    fi

    ui_box_top
    local name_styled
    _ui_blend "VIDEO MANAGER ULTIMATE" name_styled
    ui_box_row "VIDEO MANAGER ULTIMATE" "$name_styled" \
               "v${SCRIPT_VERSION}" "${UI_DIM}v${SCRIPT_VERSION}${COLOR_RESET}"
    ui_box_row "$dry_plain" "$dry_styled" "$folder" "$folder_styled"
    ui_box_bottom
    echo ""
}

# Sub-screen: cleared screen, framed header, then the screen title.
show_screen() {
    show_header
    ui_title "${1^^}"
}

show_main_menu() {
    show_header
    show_library_glance

    ui_title "MAIN MENU"
    ui_item 1 "File Operations"      "Rename, organize, flatten"
    ui_item 2 "Subtitle Generation"  "Generate, edit, translate"
    ui_item 3 "Duplicate Detection"  "Find and remove duplicates"
    ui_item 4 "Multi-Drive Catalog"  "Scan drives, search media"
    ui_item 5 "Utilities"            "Undo, trash, logs, system info"
    ui_item 6 "Settings"             "Options and preferences"
    ui_item 7 "Reddit Downloader"    "Images from a subreddit"
    ui_item 8 "Cover Art Check"      "Find folders missing folder.jpg"
    ui_item 9 "Junk Cleanup"         "What downloads leave behind: .nfo, .url"
    ui_item L "Movie Library"        "Names, details, health"
    ui_item M "Music & Offline Plans" "Organize by tags, plan for a dropping drive"
    echo ""
    UI_HINT_INDENT="  " ui_hint_line F "choose folder" D "dry run on/off" U "undo last change" "?" "help"
    echo ""
    ui_item Q "Quit" "" back
    ui_prompt "Choose"
}

show_single_operations_menu() {
    show_header

    ui_title "FILE OPERATIONS"
    ui_item 1 "Rename Files" "$(rename_options_summary)"
    ui_item 2 "Remove Dashes" "Studio - title ${SYMBOL_ARROW} Studio title"
    ui_item 3 "Fix Bracket Spacing" "[Studio]title ${SYMBOL_ARROW} [Studio] title"
    ui_item 4 "Flatten Directory" "Move videos out of subfolders"
    ui_item 5 "Full Cleanup" "Rename, then list duplicates"
    ui_item 6 "Image Operations" "Convert to JPG, fix sideways ${SYMBOL_ARROW}"
    echo ""
    ui_section "More"
    ui_item 7 "Batch Processing" "Several folders at once ${SYMBOL_ARROW}"
    ui_item 8 "Automated Workflows" "Clean up a collection ${SYMBOL_ARROW}"
    ui_item 9 "Sort New Videos" "Into your star and studio folders ${SYMBOL_ARROW}"
    echo ""
    ui_item R "Rename Options" "Pattern, dates, tidy ${SYMBOL_ARROW}"
    ui_item_toggle D "Toggle Dry Run" "$DRY_RUN"
    echo ""
    ui_item B "Back to Main Menu" "" back
    ui_prompt
}

# Rename options: pattern, date format, date position, tidy, studio spellings
show_rename_options_menu() {
    show_header

    ui_title "RENAME OPTIONS"
    ui_item 1 "Naming pattern" "${RENAME_PATTERN:-bracket}"
    if [[ "${NORMALIZE_DATES:-false}" == true ]]; then
        ui_item 2 "Dates" "${DATE_FORMAT:-dd.mm.yyyy}"
    else
        ui_item 2 "Dates" "left as they are"
    fi
    ui_item_toggle 3 "Date right after [Studio]" "${DATE_FIRST:-false}"
    ui_item_toggle 4 "Tidy names" "${TIDY_NAMES:-false}"
    ui_item 5 "Studio spellings file" "${STUDIO_ALIASES_FILE:-~/.config/vmgr/studios.conf}"
    ui_item 6 "Reset to defaults"
    echo ""
    ui_section "Example"
    ui_kv "Before" "5kporn Julia Cute (21.01.2026) 1080p rq.mp4"
    ui_kv "After" "$(rename_preview_name "5kporn Julia Cute (21.01.2026) 1080p rq.mp4")"
    echo ""
    ui_item B "Back" "" back
    ui_prompt
}

# Next entry after $1 in the space-separated list $2 (wraps around)
_cycle_word() {
    local cur="$1" w first="" take=false
    for w in $2; do
        [[ -z "$first" ]] && first="$w"
        if $take; then echo "$w"; return; fi
        [[ "$w" == "$cur" ]] && take=true
    done
    echo "$first"
}

_handle_rename_options_choice() {
    local choice="$1"
    case "$choice" in
        1)
            RENAME_PATTERN=$(_cycle_word "${RENAME_PATTERN:-bracket}" "$RENAME_PATTERNS")
            return 0
            ;;
        2)
            # off -> yy.mm.dd -> yyyy-mm-dd -> dd.mm.yyyy -> off
            if [[ "${NORMALIZE_DATES:-false}" != true ]]; then
                NORMALIZE_DATES=true; DATE_FORMAT=yy.mm.dd
            else
                case "$DATE_FORMAT" in
                    yy.mm.dd)   DATE_FORMAT=yyyy-mm-dd ;;
                    yyyy-mm-dd) DATE_FORMAT=dd.mm.yyyy ;;
                    *)          NORMALIZE_DATES=false; DATE_FIRST=false ;;
                esac
            fi
            return 0
            ;;
        3)
            if [[ "${DATE_FIRST:-false}" == true ]]; then
                DATE_FIRST=false
            else
                DATE_FIRST=true
                if [[ "${NORMALIZE_DATES:-false}" != true ]]; then
                    NORMALIZE_DATES=true; DATE_FORMAT=yy.mm.dd
                fi
            fi
            return 0
            ;;
        4)
            toggle_flag TIDY_NAMES
            return 0
            ;;
        5)
            echo ""
            ui_ask STUDIO_ALIASES_FILE "File of alias=Canonical lines (empty for the default)"
            return 0
            ;;
        6)
            RENAME_PATTERN=bracket; NORMALIZE_DATES=false; DATE_FORMAT=dd.mm.yyyy
            DATE_FIRST=false; TIDY_NAMES=false; STUDIO_ALIASES_FILE=""
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

handle_rename_options() {
    run_menu_loop show_rename_options_menu _handle_rename_options_choice false
}

show_image_ops_menu() {
    show_header

    ui_title "IMAGE OPERATIONS"
    ui_item 1 "Convert JPEG to JPG" "Rename Only"
    ui_item 2 "Convert PNG to JPG"
    ui_item 3 "Convert WebP to JPG"
    ui_item 4 "Convert HEIC to JPG"
    ui_item 5 "Convert All to JPG" "All Formats"
    ui_item 6 "Fix Sideways Photos" "Turn JPGs the right way up"
    echo ""
    ui_item_toggle R "Toggle Recursive" "$IMAGE_RECURSIVE"
    ui_item_toggle D "Toggle Dry Run" "$DRY_RUN"
    echo ""
    ui_item B "Back" "" back
    ui_prompt
}

show_batch_menu() {
    show_header

    ui_title "BATCH PROCESSING"
    ui_item 1 "Batch Rename" "Multiple Folders"
    ui_item 2 "Batch Flatten" "Multiple Folders"
    ui_item 3 "Batch Full Cleanup"
    ui_item 4 "Batch Find Duplicates" "Report only, per folder"
    echo ""
    ui_item B "Back to Main Menu" "" back
    ui_prompt
}

show_workflow_menu() {
    show_header

    ui_title "AUTOMATED WORKFLOWS"
    ui_item 1 "New Collection Setup" "Flatten + Rename + Find Duplicates"
    ui_item 2 "Deep Clean Existing Collection" "Remove Dashes + Fix Spacing + Bracket Notation"
    echo ""
    ui_item B "Back to Main Menu" "" back
    ui_prompt
}

show_duplicate_menu() {
    show_header

    ui_title "DUPLICATE DETECTION"
    ui_item 1 "Find Duplicates" "Lists them, changes nothing"
    if [[ "${ENABLE_UNDO:-true}" == true ]]; then
        ui_item 2 "Find and Remove Duplicates" "Keeps one, trashes the rest (Undo restores)"
    else
        ui_item 2 "Find and Delete Duplicates" "Keeps one. Undo is off: gone for good"
    fi
    ui_item 3 "Preview the Removal" "Shows which copy would stay"
    echo ""
    ui_item B "Back to Main Menu" "" back
    ui_prompt
}

show_junk_menu() {
    show_header

    ui_title "JUNK CLEANUP"
    ui_item 1 "Report junk files" "Nothing is changed"
    ui_item 2 "Move junk files to the trash" "Undo restores them"
    echo ""
    ui_section "Settings"
    ui_item 3 "Junk extensions" "${JUNK_EXTENSIONS:-none}"
    ui_item_toggle 4 "Also unfinished downloads" "${JUNK_INCLUDE_PARTIAL:-false}"
    echo ""
    ui_item B "Back to Main Menu" "" back
    ui_prompt
}

show_music_menu() {
    show_header

    ui_title "MUSIC & OFFLINE PLANS"
    ui_section "Drive connected"
    ui_item 1 "Report music organization" "Where each file would go; nothing changes"
    ui_item 2 "Organize music now" "Move files by their tags (Undo restores)"
    echo ""
    ui_section "Drive offline or dropping (uses the catalog)"
    ui_item 3 "Plan music"            "Write a plan from the catalog"
    ui_item 4 "Plan video rename"     "Current rename pattern"
    ui_item 5 "Plan video flatten"    "Move videos up into the folder"
    ui_item 6 "Apply a plan"          "Run or resume a plan file"
    ui_item 7 "Run everything (auto)" "Catalog, plan, apply, resume"
    echo ""
    ui_section "Settings"
    ui_item 8 "Music layout" "${MUSIC_PATTERN}"
    ui_item 9 "Library destination" "${MUSIC_DEST:-same folder}"
    echo ""
    ui_item B "Back to Main Menu" "" back
    ui_prompt
}

# Ask for a folder by typing it: the drive may be offline, so it cannot be browsed.
_music_ask_path() {
    MUSIC_MENU_PATH=""
    echo ""
    ui_ask MUSIC_MENU_PATH "Folder (it may be offline for plans)"
    MUSIC_MENU_PATH="${MUSIC_MENU_PATH/#\~/$HOME}"
    [[ -n "$MUSIC_MENU_PATH" ]]
}

_music_plan_file() {
    echo "${PLAN_DIR:-$HOME/.video-manager-logs/plans}/pending/$1-$(date +%Y%m%d-%H%M%S).plan"
}

_handle_music_choice() {
    local choice="$1" pf
    case "$choice" in
        1)
            if get_directory_input; then
                start_operation "Organize Music (report)"
                music_organize "$TARGET_FOLDER" false
                end_operation
                ui_pause
            fi
            return 0
            ;;
        2)
            if get_directory_input; then
                start_operation "Organize Music"
                music_organize "$TARGET_FOLDER" false
                echo ""
                if ui_confirm "Move these files?"; then
                    music_organize "$TARGET_FOLDER" true >/dev/null
                    log_success "Done. Utilities > Undo Last Operation puts them back."
                else
                    log_warning "Operation cancelled"
                fi
                end_operation
                ui_pause
            fi
            return 0
            ;;
        3|4|5)
            if _music_ask_path; then
                case "$choice" in
                    3) pf="$(_music_plan_file music)"; start_operation "Plan Music"; music_plan "$MUSIC_MENU_PATH" "$pf" ;;
                    4) pf="$(_music_plan_file rename)"; start_operation "Plan Rename"; plan_video_rename "$MUSIC_MENU_PATH" "$pf" ;;
                    5) pf="$(_music_plan_file flatten)"; start_operation "Plan Flatten"; plan_video_flatten "$MUSIC_MENU_PATH" "$pf" ;;
                esac
                end_operation
                ui_pause
            fi
            return 0
            ;;
        6)
            local -a found=()
            shopt -s nullglob
            found=("${PLAN_DIR:-$HOME/.video-manager-logs/plans}"/pending/*.plan)
            shopt -u nullglob
            echo ""
            (( ${#found[@]} )) && { echo "  Pending plans:"; printf '    %s\n' "${found[@]}"; echo ""; }
            ui_ask MUSIC_MENU_PATH "Plan file"
            if [[ -n "$MUSIC_MENU_PATH" ]]; then
                start_operation "Apply Plan"
                plan_apply "${MUSIC_MENU_PATH/#\~/$HOME}"
                end_operation
                ui_pause
            fi
            return 0
            ;;
        7)
            if _music_ask_path; then
                echo ""
                ui_ask AUTO_TASKS "Tasks, comma-separated: music,rename,flatten (now: $AUTO_TASKS)"
                [[ -n "$AUTO_TASKS" ]] || AUTO_TASKS=music
                start_operation "Auto: $(basename "$MUSIC_MENU_PATH")"
                auto_run "$MUSIC_MENU_PATH"
                end_operation
                ui_pause
            fi
            return 0
            ;;
        8)
            echo ""
            echo "  Use {albumartist} {artist} {album} {title} {track} {disc} {year} {genre}; / starts a folder"
            local newpat=""
            ui_ask newpat "Layout (Enter keeps: $MUSIC_PATTERN)"
            [[ "$newpat" == *"{"* ]] && MUSIC_PATTERN="$newpat"
            return 0
            ;;
        9)
            echo ""
            ui_ask MUSIC_DEST "Build the library in this folder (empty = same folder; now: ${MUSIC_DEST:-same folder})"
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

handle_music() {
    run_menu_loop show_music_menu _handle_music_choice false
}

# Fetch covers from the menu? Unset means yes when an API token is saved.
_covers_menu_fetch() {
    [[ "$COVER_FETCH" == true ]] || [[ -z "$COVER_FETCH" && -n "$(_cover_token)" ]]
}

show_covers_menu() {
    show_header

    ui_title "COVER ART CHECK"
    ui_item 1 "Check a folder" "Searches it and all subfolders"
    echo ""
    ui_section "Settings"
    ui_item 2 "Cover file names" "${COVER_FILENAMES:-folder.jpg}"
    ui_item_toggle 3 "Only folders without subfolders" "${COVER_LEAF_ONLY:-true}"
    ui_item_toggle 4 "Only folders that hold videos" "${COVER_REQUIRE_VIDEOS:-false}"
    ui_item_toggle 5 "Ignore upper/lower case" "${COVER_CASE_INSENSITIVE:-true}"
    ui_item_toggle 6 "Also list folders that have a cover" "${COVER_SHOW_PRESENT:-false}"
    ui_item 7 "Save missing list to file" "${COVER_REPORT_FILE:-off}"
    echo ""
    ui_section "Create covers"
    local _fetching=false _how="All subfolders; video frame (needs ffmpeg)"
    if _covers_menu_fetch; then _fetching=true; _how="All subfolders; ThePornDB, else frame"; fi
    ui_item 8 "Create the missing covers" "$_how"
    ui_item_toggle F "Get front and back from ThePornDB" "$_fetching"
    ui_item 9 "Frame position" "${COVER_FRAME_PERCENT:-10}% into the video"
    ui_item 0 "Cover width" "${COVER_WIDTH:-640} px"
    echo ""
    ui_item B "Back to Main Menu" "" back
    ui_prompt
}

show_subtitle_menu() {
    show_header

    ui_title "SUBTITLE GENERATION"
    ui_section "Current Settings"
    ui_kv "Model" "$WHISPER_MODEL"
    ui_kv "Format" "$SUBTITLE_FORMAT"
    ui_kv "Language" "$SUBTITLE_LANGUAGE"
    ui_kv "Parallel Jobs" "$SUBTITLE_PARALLEL_JOBS"
    print_toggle_setting "GPU Acceleration" "$SUBTITLE_USE_GPU"
    print_toggle_setting "Batch Optimization" "$SUBTITLE_OPTIMIZE_BATCH"
    print_toggle_setting "Recursive Scan" "$SUBTITLE_RECURSIVE"

    # Count active filters
    local active_filters=0
    [[ $SUBTITLE_MIN_SIZE_MB -gt 0 ]] && ((active_filters++))
    [[ $SUBTITLE_MAX_SIZE_MB -gt 0 ]] && ((active_filters++))
    [[ $SUBTITLE_MODIFIED_DAYS -gt 0 ]] && ((active_filters++))
    [[ "$SUBTITLE_SKIP_EXISTING" == true ]] && ((active_filters++))
    [[ "$SUBTITLE_INTERACTIVE_SELECT" == true ]] && ((active_filters++))

    if [[ $active_filters -gt 0 ]]; then
        ui_kv "Active Filters" "$active_filters"
    fi
    echo ""
    ui_item 1 "Generate Subtitles" "Single Directory"
    ui_item 2 "Batch Generate Subtitles" "Multiple Directories"
    ui_item 3 "Configure Subtitle Settings"
    ui_item 4 "Advanced Settings"
    ui_item 5 "Edit Existing Subtitle"
    ui_item 6 "Check Whisper Installation"
    echo ""
    ui_item B "Back to Main Menu" "" back
    ui_prompt
}


show_catalog_menu() {
    show_header

    ui_title "MULTI-DRIVE CATALOG"

    if ! command -v jq >/dev/null 2>&1; then
        echo -e "${COLOR_YELLOW}${SYMBOL_WARN} jq is not installed. Install with: ${COLOR_WHITE}sudo apt-get install jq${COLOR_RESET}"
        echo ""
    fi

    local drives files bytes
    read -r drives files bytes <<< "$(catalog_stats)"
    ui_section "Catalog Status"
    ui_kv "Cataloged Drives" "$drives"
    ui_kv "Total Media Files" "$files$([[ "${files:-0}" -gt 0 ]] && echo " ($(format_bytes "$bytes"))")"
    local sid slabel sdays
    while IFS="$_CAT_SEP" read -r sid slabel sdays; do
        echo -e "${COLOR_YELLOW}${SYMBOL_WARN} ${slabel}: $([[ -n "$sdays" ]] && echo "last scanned $sdays days ago" || echo "never scanned") - rescan with 1${COLOR_RESET}"
    done < <(catalog_stale_drives)
    echo ""

    ui_item 1 "Scan & Catalog Drive"    "Index a drive or folder"
    ui_item 2 "Cataloged Drives"        "Status and totals"
    ui_item 3 "Search Catalog"          "Works for offline drives too"
    ui_item 4 "Find Duplicate Files"    "Across every drive"
    ui_item 5 "Catalog Several Drives"  "Queue and scan in one go"
    ui_item 6 "Export Catalog Report"
    ui_item 7 "Catalog Settings"
    echo ""
    ui_item B "Back to Main Menu" "" back
    ui_prompt
}

show_utilities_menu() {
    show_header

    ui_title "UTILITIES"
    ui_item 1 "Organize by Subfolder Names" "Move videos into the folder they are named after"
    ui_item 2 "List Undo Operations" "What can be undone"
    ui_item 3 "Undo Last Operation" "Renames, flattens, conversions, organize"
    ui_item 4 "View Last 50 Log Entries"
    ui_item 5 "Open Log Directory"
    ui_item 6 "Test Filename Transformation" "Try a name, no file needed"
    ui_item 7 "Display System Information" "Versions, and which tools are missing"
    ui_item 8 "Empty Trash" "Delete trashed duplicates for good"
    echo ""
    ui_item B "Back to Main Menu" "" back
    ui_prompt
}

# Choosing a theme applies it at once, so this screen is its own preview
show_theme_menu() {
    show_header
    ui_title "COLOUR THEME"
    local i name now
    for i in "${!UI_THEMES[@]}"; do
        name="${UI_THEMES[$i]}"; now=""
        [[ "$name" == "$UI_THEME" ]] && now="  ${UI_DOT_ON} in use"
        ui_item "$(( i + 1 ))" "${name^}$now"
        [[ "$name" == plain ]] || printf '       %s\n' "$(_ui_swatch "$name")"
    done
    echo ""
    local bar plain
    _ui_bar 7 10 24 bar plain
    printf '  %s   %s%s done%s   %s%s careful%s   %s%s failed%s\n\n' "$bar" "$UI_OK" "$SYMBOL_CHECK" "$COLOR_RESET" "$UI_WARN" "$UI_WARN_MARK" "$COLOR_RESET" "$UI_ERR" "$SYMBOL_CROSS" "$COLOR_RESET"
    ui_item_toggle R "Rounded corners" "$UI_ROUNDED"
    printf '       %sNeeds a font with round ends, such as a Nerd Font, or Windows Terminal%s\n\n' "$UI_DIM" "$COLOR_RESET"
    ui_item B "Back" "" back
    ui_prompt "Try one"
}

_handle_theme_choice() {
    case "$1" in
        [1-6]) ui_set_theme "${UI_THEMES[$(( $1 - 1 ))]}" && ui_pref_set theme "$UI_THEME"; return 0 ;;
        r|R)
            if [[ "$UI_ROUNDED" == true ]]; then UI_ROUNDED=false; ui_pref_set rounded off
            elif (( ! _VM_ASCII )); then UI_ROUNDED=true; ui_pref_set rounded on; fi
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

show_settings_menu() {
    show_header

    ui_title "SETTINGS"
    ui_section "Current Configuration"
    print_toggle_setting "Dry Run Mode" "$DRY_RUN"
    print_toggle_setting "Verbose Output" "$VERBOSE"
    ui_kv "Log Directory" "$LOG_DIR"
    echo ""
    ui_item 1 "Toggle Dry Run Mode" "Show what would happen, change nothing"
    ui_item 2 "Toggle Verbose Output" "Show every step per file"
    ui_item 3 "View Supported Extensions"
    ui_item 4 "Granular Controls" "Ask per file, filters, undo on/off"
    ui_item 5 "Organize Settings"
    ui_item T "Colour theme" "${UI_THEME}"
    local _pics=false; [[ "$(ui_pref covers)" != off ]] && _pics=true
    ui_item_toggle C "Covers in the terminal" "$_pics"
    ui_item_toggle O "Read online-only files" "${INCLUDE_ONLINE_ONLY:-false}"
    echo ""
    ui_section "Profiles"
    ui_item 6 "Save Configuration"  "Name it default to always use it" toggle
    ui_item 7 "Load Configuration"  "" toggle
    ui_item 8 "List Profiles"       "" toggle
    ui_item 9 "Delete Profile"      "" toggle
    echo ""
    ui_item B "Back to Main Menu" "" back
    ui_prompt
}

show_organize_settings_menu() {
    show_header

    ui_title "ORGANIZE SETTINGS"
    ui_section "Current Settings"
    ui_kv "Default Target" "$ORGANIZE_DEFAULT_TARGET"
    ui_kv "Default Search" "$ORGANIZE_DEFAULT_SEARCH"
    print_toggle_setting "Show Progress" "$ORGANIZE_SHOW_PROGRESS"
    print_toggle_setting "Log Operations" "$ORGANIZE_LOG_OPERATIONS"
    echo ""
    ui_item 1 "Set Default Target Path"
    ui_item 2 "Set Default Search Path"
    ui_item 3 "Toggle Show Progress"
    ui_item 4 "Toggle Log Operations"
    echo ""
    ui_item B "Back to Settings" "" back
    ui_prompt
}

show_granular_controls_menu() {
    show_header

    ui_title "GRANULAR CONTROLS"

    # Count active filters
    local active_count=0
    [[ "$FILTER_BY_SIZE" == true ]] && ((active_count++))
    [[ "$FILTER_BY_DATE" == true ]] && ((active_count++))
    [[ "$FILTER_BY_PATTERN" == true ]] && ((active_count++))

    ui_section "Interactive mode"
    print_toggle_setting "Per-File Confirm" "$INTERACTIVE_CONFIRM"
    print_toggle_setting "Show Preview" "$SHOW_PREVIEW"
    print_toggle_setting "Step-by-Step" "$STEP_BY_STEP"

    echo ""
    ui_section "Filters ($active_count active)"

    print_toggle_setting "Size Filter" "$FILTER_BY_SIZE" "$([[ "$FILTER_BY_SIZE" == true ]] && echo "(${FILTER_MIN_SIZE_MB}MB - ${FILTER_MAX_SIZE_MB}MB)")"
    print_toggle_setting "Date Filter" "$FILTER_BY_DATE" "$([[ "$FILTER_BY_DATE" == true ]] && echo "(${FILTER_DAYS_OLD}+ days old)")"
    print_toggle_setting "Pattern Filter" "$FILTER_BY_PATTERN" "$([[ "$FILTER_BY_PATTERN" == true ]] && echo "($FILTER_PATTERN)")"

    echo ""
    ui_section "Processing"
    print_toggle_setting "Undo System" "$ENABLE_UNDO"

    ui_kv "Batch size" "$BATCH_SIZE files"

    echo ""
    ui_section "Options"
    ui_item 1 "Per-File Confirmation"
    ui_item 2 "Preview"
    ui_item 3 "Step-by-Step Mode"
    ui_item 4 "Size Filter"
    ui_item 5 "Date Filter"
    ui_item 6 "Pattern Filter"
    echo ""
    ui_section "Undo"
    ui_item 7 "Undo System" "" toggle
    ui_item 8 "View Undo History"
    ui_item 9 "Undo Last Operation"
    echo ""
    ui_item B "Back to Settings" "" back
    ui_prompt
}

# Show count + sample of affected files and ask for confirmation.
# $1 = operation label, $2 = directory, $3 = "deep" for flatten (mindepth 2)
# $4 = function that prints the new name of a file: then the new names are shown
confirm_destructive_op() {
    local op_label="$1"
    local directory="$2"
    local depth_mode="${3:-shallow}"
    local name_fn="${4:-}"

    local count
    if [[ "$depth_mode" == "deep" ]]; then
        count=$(find "$directory" -mindepth 2 -type f ! -path '*/.vmgr-trash/*' | grep -ciE '\.(mp4|mkv|avi|mov|wmv|flv|webm|m4v|mpg|mpeg|3gp)$' 2>/dev/null || true)
    else
        count=$(find "$directory" -maxdepth 1 -type f | grep -ciE '\.(mp4|mkv|avi|mov|wmv|flv|webm|m4v|mpg|mpeg|3gp)$' 2>/dev/null || true)
    fi
    count=${count:-0}

    echo ""
    local will="will affect"; [[ -n "$name_fn" ]] && will="will check"
    echo -e "${COLOR_YELLOW}${op_label}${COLOR_RESET} $will ${COLOR_BOLD}${count}${COLOR_RESET} $( (( count == 1 )) && echo file || echo files) in:"
    echo -e "  ${COLOR_WHITE}${directory}${COLOR_RESET}"

    if [[ "${count:-0}" -eq 0 && "$depth_mode" != "deep" ]]; then
        local nested
        nested=$(find "$directory" -mindepth 2 -type f ! -path '*/.vmgr-trash/*' | grep -ciE '\.(mp4|mkv|avi|mov|wmv|flv|webm|m4v|mpg|mpeg|3gp)$' 2>/dev/null || true)
        if [[ "${nested:-0}" -gt 0 ]]; then
            echo -e "${COLOR_CYAN}Note:${COLOR_RESET} ${nested} $( (( nested == 1 )) && echo "video is" || echo "videos are") in subfolders; this operation only looks at files directly in this folder."
            echo -e "      Use Flatten Directory first, or pick a subfolder."
        fi
    fi

    if [[ "${count:-0}" -gt 0 && -n "$name_fn" ]]; then
        echo ""
        _show_new_names "$directory" "$name_fn" "$count"
    elif [[ "${count:-0}" -gt 0 ]]; then
        ui_section "Sample"
        if [[ "$depth_mode" == "deep" ]]; then
            find "$directory" -mindepth 2 -type f ! -path '*/.vmgr-trash/*' | grep -iE '\.(mp4|mkv|avi|mov|wmv|flv|webm|m4v|mpg|mpeg|3gp)$' 2>/dev/null | head -5 | while IFS= read -r f; do
                echo -e "  $(basename "$f")"
            done
        else
            find "$directory" -maxdepth 1 -type f | grep -iE '\.(mp4|mkv|avi|mov|wmv|flv|webm|m4v|mpg|mpeg|3gp)$' 2>/dev/null | head -5 | while IFS= read -r f; do
                echo -e "  $(basename "$f")"
            done
        fi
        [[ "${count:-0}" -gt 5 ]] && echo -e "  ${COLOR_CYAN}... and $((count - 5)) more${COLOR_RESET}"
    fi

    ui_confirm "Proceed?"
}

# The first few names that would change, old and new. Looks at 60 files at most, to stay
# quick in a large folder. Args: $1 folder, $2 function printing the new name, $3 how many
# videos there are
_show_new_names() {
    local f old new seen=0 shown=0
    while IFS= read -r f; do
        (( seen >= 60 || shown >= 5 )) && break
        old="${f##*/}"; is_video_file "$old" || continue
        ((seen++))
        new="$("$2" "$old")"
        [[ "$new" == "$old" ]] && continue
        ((shown++))
        (( shown == 1 )) && ui_section "How names will change"
        printf '  %s%s%s\n    %s %s%s%s\n' "$UI_DIM" "$old" "$COLOR_RESET" "$SYMBOL_ARROW" "$COLOR_BOLD" "$new" "$COLOR_RESET"
    done < <(find "$1" -maxdepth 1 -type f | sort)
    if (( shown == 0 && seen >= $3 )); then echo "  Every name is already right: nothing would change."
    elif (( shown == 0 )); then echo "  The first $seen names are already right."
    elif (( seen < $3 )); then printf '  %sUse Dry run (D on the main menu) to see all of them%s\n' "$UI_DIM" "$COLOR_RESET"; fi
}

# Get directory input: the folder already chosen, on one key, or the folder browser
get_directory_input() {
    local key
    if [[ -n "${TARGET_FOLDER:-}" && -d "$TARGET_FOLDER" && -t 0 && -t 1 ]]; then
        printf '\n  %sFolder%s  %s\n' "$UI_DIM" "$COLOR_RESET" "$TARGET_FOLDER"
        ui_choose key 0 Y "use it" C "choose another" Esc "cancel" || return 1
        case "$key" in
            Y)   return 0 ;;
            Esc) return 1 ;;
        esac
    fi
    browse_directory
}

# Handle single operations
# Choice handler for single operations menu
_handle_single_operations_choice() {
    local choice="$1"
    case "$choice" in
        1)
            if get_directory_input; then
                if [[ "$DRY_RUN" == true ]] || confirm_destructive_op "Rename Files" "$TARGET_FOLDER" "" rename_preview_name; then
                    start_operation "Rename Files ($(rename_options_summary))"
                    rename_files_in_directory "$TARGET_FOLDER" "$DRY_RUN"
                    end_operation
                    if [[ "$DRY_RUN" == true ]]; then
                        ui_confirm "Apply these changes?" || true
                        _apply="$REPLY"
                        if [[ "${_apply,,}" == "y" ]] && confirm_destructive_op "Rename Files" "$TARGET_FOLDER" "" rename_preview_name; then
                            local DRY_RUN=false
                            start_operation "Rename Files (Apply)"
                            rename_files_in_directory "$TARGET_FOLDER" false
                            end_operation
                        fi
                    fi
                    ui_pause
                fi
            fi
            return 0
            ;;
        2)
            if get_directory_input; then
                if [[ "$DRY_RUN" == true ]] || confirm_destructive_op "Remove Dashes" "$TARGET_FOLDER" "" remove_dashes; then
                    start_operation "Remove Dashes"
                    remove_dashes_in_directory "$TARGET_FOLDER" "$DRY_RUN"
                    end_operation
                    if [[ "$DRY_RUN" == true ]]; then
                        ui_confirm "Apply these changes?" || true
                        _apply="$REPLY"
                        if [[ "${_apply,,}" == "y" ]] && confirm_destructive_op "Remove Dashes" "$TARGET_FOLDER" "" remove_dashes; then
                            local DRY_RUN=false
                            start_operation "Remove Dashes (Apply)"
                            remove_dashes_in_directory "$TARGET_FOLDER" false
                            end_operation
                        fi
                    fi
                    ui_pause
                fi
            fi
            return 0
            ;;
        3)
            if get_directory_input; then
                if [[ "$DRY_RUN" == true ]] || confirm_destructive_op "Fix Bracket Spacing" "$TARGET_FOLDER" "" fix_bracket_spacing; then
                    start_operation "Fix Bracket Spacing"
                    fix_bracket_spacing_in_directory "$TARGET_FOLDER" "$DRY_RUN"
                    end_operation
                    if [[ "$DRY_RUN" == true ]]; then
                        ui_confirm "Apply these changes?" || true
                        _apply="$REPLY"
                        if [[ "${_apply,,}" == "y" ]] && confirm_destructive_op "Fix Bracket Spacing" "$TARGET_FOLDER" "" fix_bracket_spacing; then
                            local DRY_RUN=false
                            start_operation "Fix Bracket Spacing (Apply)"
                            fix_bracket_spacing_in_directory "$TARGET_FOLDER" false
                            end_operation
                        fi
                    fi
                    ui_pause
                fi
            fi
            return 0
            ;;
        4)
            if get_directory_input; then
                if [[ "$DRY_RUN" == true ]] || confirm_destructive_op "Flatten Directory" "$TARGET_FOLDER" "deep"; then
                    start_operation "Flatten Directory"
                    flatten_directory "$TARGET_FOLDER" "$DRY_RUN"
                    end_operation
                    if [[ "$DRY_RUN" == true ]]; then
                        ui_confirm "Apply these changes?" || true
                        _apply="$REPLY"
                        if [[ "${_apply,,}" == "y" ]] && confirm_destructive_op "Flatten Directory" "$TARGET_FOLDER" "deep"; then
                            local DRY_RUN=false
                            start_operation "Flatten Directory (Apply)"
                            flatten_directory "$TARGET_FOLDER" false
                            end_operation
                        fi
                    fi
                    ui_pause
                fi
            fi
            return 0
            ;;
        5)
            if get_directory_input; then
                if [[ "$DRY_RUN" == true ]] || confirm_destructive_op "Full Cleanup" "$TARGET_FOLDER" "" rename_preview_name; then
                    workflow_deep_clean "$TARGET_FOLDER"
                    ui_pause
                fi
            fi
            return 0
            ;;
        6)
            handle_image_ops
            return 0
            ;;
        7)
            handle_batch_processing
            return 0
            ;;
        8)
            handle_workflows
            return 0
            ;;
        9) run_menu_loop show_sort_menu _handle_sort_choice true; return 0 ;;
        r|R)
            handle_rename_options
            return 0
            ;;
        d|D)
            toggle_flag_with_log DRY_RUN "Dry run mode"
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

# Handle single operations (using generic menu loop)
handle_single_operations() {
    run_menu_loop show_single_operations_menu _handle_single_operations_choice true
}

# Sorting new videos into folders that exist already (lib/sort.sh)
show_sort_menu() {
    local key path
    show_header
    ui_title "SORT NEW VIDEOS"
    ui_item 1 "Sort now" "Shows the list, then asks"
    echo ""
    ui_section "Folders"
    for key in "2 incoming New videos in" "3 stars Stars, one folder each" "4 studios Studios, one folder each"; do
        path="$(ui_pref "sort_$(cut -d' ' -f2 <<< "$key")")"
        ui_item "${key%% *}" "$(cut -d' ' -f3- <<< "$key")" "${path:-not chosen}"
    done
    printf '\n  %sStars come first; a video with no star you have goes by studio.%s\n\n' "$UI_DIM" "$COLOR_RESET"
    ui_item_toggle D "Toggle Dry Run" "$DRY_RUN"
    echo ""
    ui_item B "Back" "" back
    ui_prompt
}

_handle_sort_choice() {
    local name saved="${TARGET_FOLDER:-}" start
    case "$1" in
        1)
            if [[ -z "$(ui_pref sort_incoming)" || -z "$(ui_pref sort_stars)$(ui_pref sort_studios)" ]]; then
                log_info "First choose the folder with new videos (2), and where your stars (3) or studios (4) are"
                ui_pause; return 0
            fi
            start_operation "Sort New Videos"
            sort_incoming "$(ui_pref sort_incoming)" "$(ui_pref sort_stars)" "$(ui_pref sort_studios)" true true
            end_operation
            ui_pause
            return 0
            ;;
        2|3|4)
            case "$1" in 2) name=incoming ;; 3) name=stars ;; *) name=studios ;; esac
            start="$(ui_pref "sort_$name")"
            browse_directory "${start:-$saved}" && ui_pref_set "sort_$name" "$TARGET_FOLDER"
            TARGET_FOLDER="$saved"
            return 0
            ;;
        d|D) toggle_flag_with_log DRY_RUN "Dry run mode"; return 0 ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

# Choice handler for image operations menu
# Returns: 0=continue, 1=break, 2=invalid
_handle_image_ops_choice() {
    local choice="$1"
    case "$choice" in
        1)
            if get_directory_input; then
                start_operation "Convert JPEG to JPG"
                convert_jpeg_to_jpg "$TARGET_FOLDER" "$DRY_RUN" "$IMAGE_RECURSIVE"
                end_operation
                ui_pause
            fi
            return 0
            ;;
        2)
            if get_directory_input; then
                start_operation "Convert PNG to JPG"
                convert_png_to_jpg "$TARGET_FOLDER" "$DRY_RUN" "$IMAGE_RECURSIVE"
                end_operation
                ui_pause
            fi
            return 0
            ;;
        3)
            if get_directory_input; then
                start_operation "Convert WebP to JPG"
                convert_webp_to_jpg "$TARGET_FOLDER" "$DRY_RUN" "$IMAGE_RECURSIVE"
                end_operation
                ui_pause
            fi
            return 0
            ;;
        4)
            if get_directory_input; then
                start_operation "Convert HEIC to JPG"
                convert_heic_to_jpg "$TARGET_FOLDER" "$DRY_RUN" "$IMAGE_RECURSIVE"
                end_operation
                ui_pause
            fi
            return 0
            ;;
        5)
            if get_directory_input; then
                start_operation "Convert All Images to JPG"
                convert_all_images_to_jpg "$TARGET_FOLDER" "$DRY_RUN" "$IMAGE_RECURSIVE"
                end_operation
                ui_pause
            fi
            return 0
            ;;
        6)
            if get_directory_input; then
                start_operation "Fix Sideways Photos"
                turn_sideways_photos "$TARGET_FOLDER" true "$IMAGE_RECURSIVE" true
                end_operation
                ui_pause
            fi
            return 0
            ;;
        r|R)
            toggle_flag_with_log IMAGE_RECURSIVE "Recursive mode"
            return 0
            ;;
        d|D)
            toggle_flag_with_log DRY_RUN "Dry run mode"
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

# Handle image operations (using generic menu loop)
handle_image_ops() {
    run_menu_loop show_image_ops_menu _handle_image_ops_choice true
}

# Choice handler for batch processing menu
# Returns: 0=continue, 1=break, 2=invalid
_handle_batch_choice() {
    local choice="$1"
    case "$choice" in
        1)
            batch_rename_interactive
            [[ $? -eq 2 ]] || ui_pause
            return 0
            ;;
        2)
            batch_flatten_interactive
            [[ $? -eq 2 ]] || ui_pause
            return 0
            ;;
        3)
            batch_cleanup_interactive
            [[ $? -eq 2 ]] || ui_pause
            return 0
            ;;
        4)
            batch_duplicates_interactive
            [[ $? -eq 2 ]] || ui_pause
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

# Handle batch processing (using generic menu loop)
handle_batch_processing() {
    run_menu_loop show_batch_menu _handle_batch_choice true
}

# Choice handler for workflows menu
# Returns: 0=continue, 1=break, 2=invalid
_handle_workflow_choice() {
    local choice="$1"
    case "$choice" in
        1)
            if get_directory_input; then
                if [[ "$DRY_RUN" == true ]] || ui_confirm "This will flatten, rename and look for duplicates in $TARGET_FOLDER. Continue?"; then
                    start_operation "New Collection Setup"
                    workflow_new_collection "$TARGET_FOLDER"
                    end_operation
                    ui_pause
                fi
            fi
            return 0
            ;;
        2)
            if get_directory_input; then
                if [[ "$DRY_RUN" == true ]] || ui_confirm "This will rename and look for duplicates in $TARGET_FOLDER. Continue?"; then
                    start_operation "Deep Clean"
                    workflow_deep_clean "$TARGET_FOLDER"
                    end_operation
                    ui_pause
                fi
            fi
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

# Handle workflows (using generic menu loop)
handle_workflows() {
    run_menu_loop show_workflow_menu _handle_workflow_choice true
}

# Choice handler for duplicate detection menu
_handle_duplicates_choice() {
    local choice="$1"
    case "$choice" in
        1)
            if get_directory_input; then
                start_operation "Find Duplicates (Report Only)"
                find_duplicates "$TARGET_FOLDER" "report"
                end_operation
                ui_pause
            fi
            return 0
            ;;
        2)
            if get_directory_input; then
                start_operation "Find and Delete Duplicates"
                echo ""
                local go_ahead=false
                if [[ "${ENABLE_UNDO:-true}" == true ]]; then
                    log_info "Duplicates are moved to a hidden .vmgr-trash folder; Utilities > Undo Last Operation puts them back."
                    ui_confirm "Move the duplicate files to the trash?" && go_ahead=true
                else
                    log_warning "Undo is off: duplicates will be DELETED for good!"
                    ui_ask confirm "Are you sure? (type 'yes' to confirm)"
                    [[ "$confirm" == "yes" ]] && go_ahead=true
                fi
                if $go_ahead; then
                    find_duplicates "$TARGET_FOLDER" "delete"
                else
                    log_warning "Operation cancelled"
                fi
                end_operation
                ui_pause
            fi
            return 0
            ;;
        3)
            local old_dry_run="$DRY_RUN"
            DRY_RUN=true
            if get_directory_input; then
                start_operation "Find Duplicates (Dry Run)"
                find_duplicates "$TARGET_FOLDER" "delete"
                end_operation
                ui_pause
            fi
            DRY_RUN="$old_dry_run"
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

# Choice handler for the junk cleanup menu
_handle_junk_choice() {
    local choice="$1"
    case "$choice" in
        1)
            if get_directory_input; then
                start_operation "Report Junk Files"
                clean_junk "$TARGET_FOLDER" false
                end_operation
                ui_pause
            fi
            return 0
            ;;
        2)
            if get_directory_input; then
                start_operation "Clean Junk Files"
                clean_junk "$TARGET_FOLDER" false
                echo ""
                if ui_confirm "Move these files to the trash?"; then
                    clean_junk "$TARGET_FOLDER" true >/dev/null
                    log_success "Done. Utilities > Undo Last Operation puts them back."
                else
                    log_warning "Operation cancelled"
                fi
                end_operation
                ui_pause
            fi
            return 0
            ;;
        3)
            echo ""
            ui_ask JUNK_EXTENSIONS "Extensions that count as junk, comma-separated (now: ${JUNK_EXTENSIONS:-none})"
            return 0
            ;;
        4) toggle_flag JUNK_INCLUDE_PARTIAL; return 0 ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

handle_junk() {
    run_menu_loop show_junk_menu _handle_junk_choice false
}

# Ask once whether unclear matches should be shown for a choice (sets TPDB_CHOOSE)
_movie_offer_choose() {
    if ui_confirm "Let you choose when it is not clear which movie it is?"; then TPDB_CHOOSE=true; else TPDB_CHOOSE=false; fi
}

show_movies_menu() {
    show_header

    ui_title "MOVIE LIBRARY"
    ui_item 1 "Get new movies ready" "Name, details, covers"
    ui_item 2 "Save movie details" "For Jellyfin and Kodi"
    ui_item 3 "Rename movie folders" "Preview first"
    ui_item 4 "Library health" "Broken, missing, copies"
    ui_item F "Fix what it found" "Play, replace or trash"
    ui_item W "Poster wall" "Every cover on one web page"
    echo ""
    ui_section "Settings"
    local _lib; _lib="$(ui_pref library)"
    [[ -n "$_lib" ]] && _ui_short_path "$_lib" 50 _lib
    ui_item M "My library folder" "${_lib:-not chosen}"
    ui_item 5 "Folder names" "${MOVIE_NAME_PATTERN}"
    ui_item_toggle 6 "Subtitles for new movies" "${MOVIE_SUBTITLES:-false}"
    ui_item 7 "Low resolution is below" "${HEALTH_MIN_HEIGHT}p"
    echo ""
    ui_item B "Back to Main Menu" "" back
    ui_prompt
}

# These work on the folder chosen before, so one screen can lead to the next
_movie_wall_here() {
    reset_statistics
    start_operation "Poster Wall"
    library_gallery "$TARGET_FOLDER"
    end_operation
    [[ -n "$GALLERY_FILE" ]] && ui_confirm "Open it in your browser?" y && gallery_open
    ui_pause
}
_movie_details_here() {
    reset_statistics
    start_operation "Save Movie Details"
    movie_details "$TARGET_FOLDER"
    end_operation
    ui_pause_next W "Poster wall" _movie_wall_here
}
_movie_health_here() {
    reset_statistics
    start_operation "Library Health"
    library_health "$TARGET_FOLDER"
    end_operation
    local -a fix=()
    (( ${#HEALTH_ITEMS[@]} > 0 )) && fix=(F "Fix the videos" handle_health_fix)
    ui_pause_next "${fix[@]}" C "Get the missing covers" _covers_check_here D "Save the missing details" _movie_details_here
}
_covers_check_here() {
    reset_statistics
    start_operation "Check Cover Art"
    local _make="$COVER_MAKE"; COVER_MAKE=false
    check_cover_art "$TARGET_FOLDER"
    _covers_offer_create
    COVER_MAKE="$_make"
    end_operation
    ui_pause_next W "Poster wall" _movie_wall_here
}

_handle_movies_choice() {
    local choice="$1" TPDB_CHOOSE=false
    case "$choice" in
        1)
            get_directory_input || return 0
            _movie_offer_choose
            # a preview first; choices made in it are remembered for the real run
            local _dry="$DRY_RUN"
            DRY_RUN=true
            start_operation "New Movies"
            movie_new "$TARGET_FOLDER"
            DRY_RUN="$_dry"
            if [[ "$DRY_RUN" != true ]] && (( STATS[movies_renamed] + STATS[movies_info] + STATS[covers_made] + STATS[movies_nomatch] > 0 )) &&
               ui_confirm "Do this now?"; then
                reset_statistics
                movie_new "$TARGET_FOLDER"
            else
                DRY_RUN=true
            fi
            end_operation
            DRY_RUN="$_dry"
            ui_pause_next W "Poster wall" _movie_wall_here H "Library health" _movie_health_here
            return 0
            ;;
        2)
            get_directory_input || return 0
            _movie_offer_choose
            start_operation "Save Movie Details"
            movie_details "$TARGET_FOLDER"
            end_operation
            ui_pause_next W "Poster wall" _movie_wall_here
            return 0
            ;;
        3)
            get_directory_input || return 0
            _movie_offer_choose
            local _dry="$DRY_RUN"
            start_operation "Rename Movies"
            movie_rename "$TARGET_FOLDER" false
            if [[ "$DRY_RUN" != true ]] && (( STATS[movies_renamed] > 0 )) && ui_confirm "Rename $(plural "${STATS[movies_renamed]}" movie) now?"; then
                reset_statistics
                movie_rename "$TARGET_FOLDER" true
            else
                DRY_RUN=true    # the summary says "to rename"
            fi
            end_operation
            DRY_RUN="$_dry"
            ui_pause_next W "Poster wall" _movie_wall_here H "Library health" _movie_health_here
            return 0
            ;;
        4)
            get_directory_input || return 0
            _movie_health_here
            return 0
            ;;
        f|F) handle_health_fix; return 0 ;;
        w|W)
            get_directory_input || return 0
            _movie_wall_here
            return 0
            ;;
        m|M)
            get_directory_input || return 0
            ui_pref_set library "$TARGET_FOLDER"
            library_stats_refresh 0
            return 0
            ;;
        5)
            echo ""
            local pattern
            ui_ask pattern "Folder names, with {title} {year} {studio} (now: ${MOVIE_NAME_PATTERN})"
            if [[ "$pattern" == *"{title}"* && "$pattern" != */* ]]; then MOVIE_NAME_PATTERN="$pattern"
            elif [[ -n "$pattern" ]]; then log_error "It needs {title}, and no /"; ui_pause; fi
            return 0
            ;;
        6) toggle_flag MOVIE_SUBTITLES; return 0 ;;
        7)
            echo ""
            local height
            ui_ask height "Lowest height that is fine, such as 720 or 1080 (now: ${HEALTH_MIN_HEIGHT})"
            [[ "$height" =~ ^[1-9][0-9]{2,3}$ ]] && HEALTH_MIN_HEIGHT="$height"
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

handle_movies() {
    run_menu_loop show_movies_menu _handle_movies_choice
}

# After a check that found something missing: offer to create it, from ThePornDB or
# from a video frame, whichever the menu is set to.
_covers_offer_create() {
    (( ${STATS[covers_missing]:-0} + ${STATS[covers_backless]:-0} > 0 )) || return 0
    local from="a video frame" fetch="$COVER_FETCH" show="$COVER_SHOW_PRESENT"
    if _covers_menu_fetch; then COVER_FETCH=true; from="ThePornDB, else a video frame"; else COVER_FETCH=false; fi
    echo ""
    if ui_confirm "Create the missing covers now (from $from)?"; then
        local TPDB_CHOOSE=false
        [[ "$COVER_FETCH" == true ]] && _movie_offer_choose
        COVER_MAKE=true COVER_SHOW_PRESENT=false
        check_cover_art "$TARGET_FOLDER"
        COVER_MAKE=false
        [[ "$DRY_RUN" == true ]] || log_success "Done. Remove a cover you do not like and run again, or replace it by hand."
    fi
    COVER_FETCH="$fetch" COVER_SHOW_PRESENT="$show"
}

# Choice handler for the cover art menu
_handle_covers_choice() {
    local choice="$1"
    case "$choice" in
        1)
            if get_directory_input; then
                _covers_check_here
            fi
            return 0
            ;;
        2)
            echo ""
            ui_ask COVER_FILENAMES "Names that count as a cover, comma-separated (now: ${COVER_FILENAMES:-folder.jpg})"
            [[ -z "$COVER_FILENAMES" ]] && COVER_FILENAMES="folder.jpg"
            return 0
            ;;
        3) toggle_flag COVER_LEAF_ONLY; return 0 ;;
        4) toggle_flag COVER_REQUIRE_VIDEOS; return 0 ;;
        5) toggle_flag COVER_CASE_INSENSITIVE; return 0 ;;
        6) toggle_flag COVER_SHOW_PRESENT; return 0 ;;
        7)
            echo ""
            ui_ask COVER_REPORT_FILE "File to write the missing folders to (empty for none)"
            return 0
            ;;
        8)
            if get_directory_input; then
                start_operation "Check Cover Art"
                local _show="$COVER_SHOW_PRESENT"; COVER_SHOW_PRESENT=false
                COVER_MAKE=false
                local _fetch="$COVER_FETCH"
                if _covers_menu_fetch; then COVER_FETCH=true; else COVER_FETCH=false; fi
                check_cover_art "$TARGET_FOLDER"
                COVER_SHOW_PRESENT="$_show"
                _covers_offer_create
                COVER_FETCH="$_fetch"
                end_operation
                ui_pause
            fi
            return 0
            ;;
        f|F)
            if _covers_menu_fetch; then COVER_FETCH=false; else COVER_FETCH=true; fi
            return 0
            ;;
        9)
            echo ""
            ui_ask COVER_FRAME_PERCENT "Take the frame this many percent into the video, 1-99 (now: ${COVER_FRAME_PERCENT:-10})"
            [[ "$COVER_FRAME_PERCENT" =~ ^[0-9]+$ ]] && (( COVER_FRAME_PERCENT >= 1 && COVER_FRAME_PERCENT <= 99 )) || COVER_FRAME_PERCENT=10
            return 0
            ;;
        0)
            echo ""
            ui_ask COVER_WIDTH "Width in pixels, 0 for the original size (now: ${COVER_WIDTH:-640})"
            [[ "$COVER_WIDTH" =~ ^[0-9]+$ ]] || COVER_WIDTH=640
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

handle_covers() {
    run_menu_loop show_covers_menu _handle_covers_choice false
}

# Handle duplicate detection (using generic menu loop)

handle_duplicates() {
    run_menu_loop show_duplicate_menu _handle_duplicates_choice true
}

# Configure basic subtitle settings (model, format, language)
_handle_subtitle_configure() {
    local model_choice format_choice lang_choice
    _draw_model_picker() {
    show_screen "Configure Subtitle Settings"
    ui_section "Whisper model (now: $WHISPER_MODEL)"
    ui_item 1 "tiny"   "Fastest, least accurate"
    ui_item 2 "base"   "Quick, misses more"
    ui_item 3 "small"  "Best choice without a graphics card (default)"
    ui_item 4 "medium" "About 3 times slower than small"
    ui_item 5 "large"  "Slowest; for a graphics card"
    ui_prompt "Model"
    }
    local now=3
    case "$WHISPER_MODEL" in tiny) now=1 ;; base) now=2 ;; medium) now=4 ;; large*) now=5 ;; esac
    ui_pick model_choice _draw_model_picker "$now"
    case "$model_choice" in
        1) WHISPER_MODEL="tiny" ;;
        2) WHISPER_MODEL="base" ;;
        3) WHISPER_MODEL="small" ;;
        4) WHISPER_MODEL="medium" ;;
        5) WHISPER_MODEL="large" ;;
    esac

    _draw_format_picker() {
    show_screen "Configure Subtitle Settings"
    ui_section "Output format (now: $SUBTITLE_FORMAT)"
    ui_item 1 "srt"  "SubRip (default)"
    ui_item 2 "vtt"  "WebVTT"
    ui_item 3 "txt"  "Plain text"
    ui_item 4 "json" "JSON"
    ui_prompt "Format"
    }
    case "$SUBTITLE_FORMAT" in vtt) now=2 ;; txt) now=3 ;; json) now=4 ;; *) now=1 ;; esac
    ui_pick format_choice _draw_format_picker "$now"
    case "$format_choice" in
        1) SUBTITLE_FORMAT="srt" ;;
        2) SUBTITLE_FORMAT="vtt" ;;
        3) SUBTITLE_FORMAT="txt" ;;
        4) SUBTITLE_FORMAT="json" ;;
    esac

    echo ""
    ui_section "Language (now: $SUBTITLE_LANGUAGE)"
    printf '  %sA code such as en, es, fr, or auto to detect. Enter keeps the current one.%s\n' "$UI_DIM" "$COLOR_RESET"
    ui_ask lang_choice "Language"
    [[ -n "$lang_choice" ]] && SUBTITLE_LANGUAGE="$lang_choice"

    echo ""
    log_success "Settings updated!"
    log_info "Model: $WHISPER_MODEL | Format: $SUBTITLE_FORMAT | Language: $SUBTITLE_LANGUAGE"
    ui_pause
}

# Configure advanced subtitle settings (GPU, parallel, toggles, filters)
_handle_subtitle_advanced() {
    _draw_advanced_picker() {
    show_screen "Advanced Subtitle Settings"

    ui_item_toggle 1 "Toggle GPU Acceleration" "$SUBTITLE_USE_GPU"
    ui_item 2 "Set Parallel Jobs" "now: $SUBTITLE_PARALLEL_JOBS"
    ui_item_toggle 3 "Toggle Batch Optimization" "$SUBTITLE_OPTIMIZE_BATCH"
    ui_item_toggle 4 "Toggle Auto-Punctuation" "$SUBTITLE_AUTO_PUNCTUATION"
    ui_item_toggle 5 "Toggle Interactive Editing" "$SUBTITLE_INTERACTIVE_EDIT"
    ui_item_toggle 6 "Toggle Auto-Edit" "$SUBTITLE_AUTO_EDIT"
    echo ""
    ui_section "Recursive Scanning"
    ui_item_toggle 7 "Toggle Recursive Mode" "$SUBTITLE_RECURSIVE"
    ui_item 8 "Set Max Depth" "now: $SUBTITLE_MAX_DEPTH"
    ui_item 9 "Set Max Files" "now: $SUBTITLE_MAX_FILES"
    ui_item F "Configure Filters & Selection"
    echo ""
    ui_section "Quiet Videos"
    ui_item_toggle S "Listen for soft speech" "$SUBTITLE_SENSITIVE"
    echo ""
    ui_item B "Back" "" back
    ui_prompt
    }
    local adv_choice
    ui_pick adv_choice _draw_advanced_picker || return 0

    case "$adv_choice" in
        ESC|b|B|q|Q) return 0 ;;
        1)
            if [[ "$SUBTITLE_USE_GPU" == true ]]; then
                SUBTITLE_USE_GPU=false
                log_info "GPU acceleration disabled"
            else
                SUBTITLE_USE_GPU=true
                if detect_gpu; then
                    log_success "GPU acceleration enabled"
                else
                    log_warning "GPU not detected on this system"
                fi
            fi
            ;;
        2)
            ui_ask jobs "Enter number of parallel jobs (1-8)"
            if [[ $jobs -ge 1 && $jobs -le 8 ]]; then
                SUBTITLE_PARALLEL_JOBS=$jobs
                log_success "Parallel jobs set to: $jobs"
            else
                log_error "Invalid number. Must be 1-8"
            fi
            ;;
        3)
            [[ "$SUBTITLE_OPTIMIZE_BATCH" == true ]] && SUBTITLE_OPTIMIZE_BATCH=false || SUBTITLE_OPTIMIZE_BATCH=true
            log_success "Batch optimization toggled"
            ;;
        4)
            [[ "$SUBTITLE_AUTO_PUNCTUATION" == true ]] && SUBTITLE_AUTO_PUNCTUATION=false || SUBTITLE_AUTO_PUNCTUATION=true
            log_success "Auto-punctuation toggled"
            ;;
        5)
            [[ "$SUBTITLE_INTERACTIVE_EDIT" == true ]] && SUBTITLE_INTERACTIVE_EDIT=false || SUBTITLE_INTERACTIVE_EDIT=true
            log_success "Interactive editing toggled"
            ;;
        6)
            [[ "$SUBTITLE_AUTO_EDIT" == true ]] && SUBTITLE_AUTO_EDIT=false || SUBTITLE_AUTO_EDIT=true
            log_success "Auto-edit toggled"
            ;;
        7)
            if [[ "$SUBTITLE_RECURSIVE" == true ]]; then
                SUBTITLE_RECURSIVE=false
                log_info "Recursive mode DISABLED - will only scan current directory"
            else
                SUBTITLE_RECURSIVE=true
                log_success "Recursive mode ENABLED - will scan subdirectories"
                log_info "Max depth: $SUBTITLE_MAX_DEPTH levels | Max files: $SUBTITLE_MAX_FILES files"
            fi
            ;;
        8)
            ui_ask depth "Enter maximum recursion depth (1-50)"
            if [[ $depth -ge 1 && $depth -le 50 ]]; then
                SUBTITLE_MAX_DEPTH=$depth
                log_success "Max depth set to: $depth"
            else
                log_error "Invalid depth. Must be 1-50"
            fi
            ;;
        9)
            ui_ask max_files "Enter maximum files to process (1-10000)"
            if [[ $max_files -ge 1 && $max_files -le 10000 ]]; then
                SUBTITLE_MAX_FILES=$max_files
                log_success "Max files set to: $max_files"
            else
                log_error "Invalid number. Must be 1-10000"
            fi
            ;;
        s|S|11)
            if [[ "$SUBTITLE_SENSITIVE" == true ]]; then
                SUBTITLE_SENSITIVE=false
                log_success "Soft speech: off"
            else
                SUBTITLE_SENSITIVE=true
                log_success "Soft speech: on"
                log_info "Finds more lines in quiet videos, but adds some wrong ones in noisy scenes"
            fi
            ;;
        f|F|10)
            # Filters & Selection submenu
            _draw_sub_filter_picker() {
            show_screen "Advanced Filters & Selection"
            ui_section "Current Filters"
            ui_kv "Min Size" "${SUBTITLE_MIN_SIZE_MB} MB"
            ui_kv "Max Size" "${SUBTITLE_MAX_SIZE_MB} MB (0=unlimited)"
            ui_kv "Modified" "${SUBTITLE_MODIFIED_DAYS} days (0=all)"
            print_toggle_setting "Skip Existing" "$SUBTITLE_SKIP_EXISTING"
            print_toggle_setting "Show Dir Stats" "$SUBTITLE_SHOW_DIR_STATS"
            print_toggle_setting "Interactive Select" "$SUBTITLE_INTERACTIVE_SELECT"
            ui_kv "Min Depth" "${SUBTITLE_MIN_DEPTH}"
            ui_kv "Skip Patterns" "${#SUBTITLE_SKIP_PATTERNS[@]} patterns"
            echo ""
            ui_item 1 "Set Minimum File Size (MB)"
            ui_item 2 "Set Maximum File Size (MB)"
            ui_item 3 "Set Modified Days Filter"
            ui_item 4 "Toggle Skip Existing Subtitles"
            ui_item 5 "Toggle Show Directory Stats"
            ui_item 6 "Toggle Interactive Directory Selection"
            ui_item 7 "Set Minimum Depth"
            ui_item 8 "Manage Skip Patterns"
            ui_item 9 "Reset All Filters to Default"
            echo ""
            ui_item B "Back" "" back
            ui_prompt
            }
            local filter_choice
            ui_pick filter_choice _draw_sub_filter_picker || return 0

            case "$filter_choice" in
                ESC|b|B|q|Q) return 0 ;;
                1)
                    ui_ask min_size "Enter minimum file size in MB (0=no limit)"
                    if [[ $min_size -ge 0 ]]; then
                        SUBTITLE_MIN_SIZE_MB=$min_size
                        log_success "Minimum size set to: ${min_size}MB"
                    else
                        log_error "Invalid size"
                    fi
                    ;;
                2)
                    ui_ask max_size "Enter maximum file size in MB (0=no limit)"
                    if [[ $max_size -ge 0 ]]; then
                        SUBTITLE_MAX_SIZE_MB=$max_size
                        log_success "Maximum size set to: ${max_size}MB"
                    else
                        log_error "Invalid size"
                    fi
                    ;;
                3)
                    ui_ask days "Process files modified in last N days (0=all files)"
                    if [[ $days -ge 0 ]]; then
                        SUBTITLE_MODIFIED_DAYS=$days
                        log_success "Date filter set to: ${days} days"
                    else
                        log_error "Invalid number of days"
                    fi
                    ;;
                4)
                    if [[ "$SUBTITLE_SKIP_EXISTING" == true ]]; then
                        SUBTITLE_SKIP_EXISTING=false
                        log_info "Will process videos even if subtitles exist"
                    else
                        SUBTITLE_SKIP_EXISTING=true
                        log_success "Will skip videos that already have subtitles"
                    fi
                    ;;
                5)
                    [[ "$SUBTITLE_SHOW_DIR_STATS" == true ]] && SUBTITLE_SHOW_DIR_STATS=false || SUBTITLE_SHOW_DIR_STATS=true
                    log_success "Directory statistics toggled"
                    ;;
                6)
                    if [[ "$SUBTITLE_INTERACTIVE_SELECT" == true ]]; then
                        SUBTITLE_INTERACTIVE_SELECT=false
                        log_info "Interactive selection DISABLED - will process all subdirectories"
                    else
                        SUBTITLE_INTERACTIVE_SELECT=true
                        log_success "Interactive selection ENABLED - you'll choose which folders to process"
                    fi
                    ;;
                7)
                    ui_ask min_depth "Enter minimum depth (0=include current dir, 1=subdirs only)"
                    if [[ $min_depth -ge 0 && $min_depth -le 50 ]]; then
                        SUBTITLE_MIN_DEPTH=$min_depth
                        log_success "Minimum depth set to: $min_depth"
                    else
                        log_error "Invalid depth. Must be 0-50"
                    fi
                    ;;
                8)
                    echo ""
                    ui_section "Current Skip Patterns"
                    for i in "${!SUBTITLE_SKIP_PATTERNS[@]}"; do
                        printf '  %s%2d%s  %s\n' "$UI_ACCENT" "$i" "$COLOR_RESET" "${SUBTITLE_SKIP_PATTERNS[$i]}"
                    done
                    echo ""
                    echo "Common patterns: .* (hidden), _* (underscore), tmp, temp, Trash"
                    echo "Leave empty to keep current patterns"
                    echo ""
                    ui_ask new_patterns "Enter new patterns (space-separated)"
                    if [[ -n "$new_patterns" ]]; then
                        read -ra SUBTITLE_SKIP_PATTERNS <<< "$new_patterns"
                        log_success "Skip patterns updated: ${SUBTITLE_SKIP_PATTERNS[*]}"
                    fi
                    ;;
                9)
                    SUBTITLE_MIN_SIZE_MB=0
                    SUBTITLE_MAX_SIZE_MB=0
                    SUBTITLE_MODIFIED_DAYS=0
                    SUBTITLE_SKIP_EXISTING=true
                    SUBTITLE_SHOW_DIR_STATS=true
                    SUBTITLE_INTERACTIVE_SELECT=false
                    SUBTITLE_MIN_DEPTH=1
                    SUBTITLE_SKIP_PATTERNS=(".*" "_*" "node_modules" ".git" ".svn" "Trash" "tmp" "temp")
                    log_success "All filters reset to default values"
                    ;;
            esac
            ;;
    esac
    ui_pause
}

# Choice handler for subtitle generation menu
# Returns: 0=continue, 1=break, 2=invalid
_handle_subtitles_choice() {
    local choice="$1"
    case "$choice" in
        1)
            if get_directory_input; then
                start_operation "Generate Subtitles"
                SUBTITLE_CARD_FOLLOWS=true generate_subtitles_in_directory "$TARGET_FOLDER" "$WHISPER_MODEL" "$SUBTITLE_FORMAT" "$SUBTITLE_LANGUAGE" "$DRY_RUN"
                end_operation
                ui_pause
            fi
            return 0
            ;;
        2)
            batch_generate_subtitles
            [[ $? -eq 2 ]] || ui_pause
            return 0
            ;;
        3)
            _handle_subtitle_configure
            return 0
            ;;
        4)
            _handle_subtitle_advanced
            return 0
            ;;
        5)
            # Edit existing subtitle
            show_screen "Edit Existing Subtitle"
            ui_ask subtitle_path "Enter subtitle file path"

            if [[ -f "$subtitle_path" ]]; then
                edit_subtitle_interactive "$subtitle_path"
            else
                log_error "File not found: $subtitle_path"
            fi
            ui_pause
            return 0
            ;;
        6)
            # Check whisper installation
            show_screen "Checking Whisper Installation"

            if check_whisper_installation; then
                local whisper_cmd=$(get_whisper_command)
                local whisper_out whisper_rc=0
                echo -e "${COLOR_WHITE}Testing ${whisper_cmd}...${COLOR_RESET}"
                whisper_out="$(run_with_timeout 30 "$whisper_cmd" --help 2>&1)" || whisper_rc=$?
                if [[ $whisper_rc -eq 0 ]]; then
                    log_success "Whisper is installed and working: $whisper_cmd"
                else
                    log_error "Found '$whisper_cmd', but it fails to run"
                    printf '  %s%s%s\n' "$UI_DIM" "$(printf '%s\n' "$whisper_out" | sed '/^[[:space:]]*$/d' | tail -n 1)" "$COLOR_RESET"
                    echo ""
                    echo "  Reinstall it with:  pip install -U openai-whisper"
                fi
            else
                log_error "Whisper is not installed!"
                echo ""
                ui_section "Installation Instructions"
                echo ""
                ui_section "Option 1 - OpenAI Whisper (Python)"
                echo "  pip install -U openai-whisper"
                echo ""
                ui_section "Option 2 - whisper.cpp (C++, faster)"
                echo "  git clone https://github.com/ggerganov/whisper.cpp"
                echo "  cd whisper.cpp && make"
                echo "  # Add to PATH or create symlink"
                echo ""
            fi
            ui_pause
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

# Handle subtitle generation (using generic menu loop)
handle_subtitles() {
    run_menu_loop show_subtitle_menu _handle_subtitles_choice true
}

# Choice handler for catalog operations menu
# Returns: 0=continue, 1=break, 2=invalid
_handle_catalog_choice() {
    local choice="$1"
    case "$choice" in
        1)
            # Scan & catalog a drive or folder
            _catalog_require_jq || { ui_pause; return 0; }
            local -a mounts=()
            mapfile -t mounts < <(catalog_detect_mounts)
            _draw_drive_picker() {
            show_screen "Scan & Catalog a Drive"
            ui_section "Drives found"
            if (( ${#mounts[@]} == 0 )); then
                printf '  %s(none detected: browse for a folder or type a path)%s\n' "$UI_DIM" "$COLOR_RESET"
            fi
            local i space
            for (( i = 0; i < ${#mounts[@]} && i < 9; i++ )); do
                space="$(df -hP "${mounts[$i]}" 2>/dev/null | awk 'NR==2 {print $4 " free of " $2}')"
                ui_item $(( i + 1 )) "${mounts[$i]}" "$space"
            done
            echo ""
            ui_item F "Browse for a folder" "" toggle
            ui_item T "Type a path" "" toggle
            ui_prompt "Choose"
            }
            local pick scan_target=""
            ui_pick pick _draw_drive_picker
            case "$pick" in
                [1-9])
                    (( pick <= ${#mounts[@]} )) && scan_target="${mounts[$(( pick - 1 ))]}"
                    ;;
                f|F)
                    local saved_target="$TARGET_FOLDER"
                    browse_directory && scan_target="$TARGET_FOLDER"
                    TARGET_FOLDER="$saved_target"
                    ;;
                t|T)
                    ui_ask scan_target "Path"
                    scan_target="${scan_target/#\~/$HOME}"
                    ;;
            esac
            [[ -z "$scan_target" ]] && return 0

            start_operation "Catalog: $(basename "$scan_target")"
            catalog_drive "$scan_target" true
            end_operation
            ui_pause
            return 0
            ;;
        2)
            # List all cataloged drives
            show_screen "Cataloged Drives"
            list_cataloged_drives
            ui_pause
            return 0
            ;;
        3)
            # Search catalog
            _catalog_require_jq || { ui_pause; return 0; }
            _draw_filter_picker() {
            show_screen "Search Catalog"
            ui_section "Filter by media type"
            ui_item 1 "All media"
            ui_item 2 "Videos only"
            ui_item 3 "Images only"
            ui_item 4 "Audio only"
            ui_prompt "Filter"
            }
            local filter_choice
            ui_pick filter_choice _draw_filter_picker

            local media_filter="all"
            case "$filter_choice" in
                2) media_filter="video" ;;
                3) media_filter="image" ;;
                4) media_filter="audio" ;;
                ESC) return 0 ;;
                *) media_filter="all" ;;
            esac

            echo ""
            printf '  %sA name or folder, a hash prefix (6+ characters), a resolution such as 1920x1080, or a camera.%s\n' "$UI_DIM" "$COLOR_RESET"
            ui_ask search_term "Search for"

            if [[ -n "$search_term" ]]; then
                echo ""
                search_catalog "$search_term" "$media_filter"
                ui_pause
            fi
            return 0
            ;;
        4)
            # Find duplicate files across drives
            show_screen "Duplicates Across Drives"
            show_duplicates_report

            # Offer to clean up: drives that hold copies of files that also exist on another online drive
            local -a dup_drives=()
            mapfile -t dup_drives < <(catalog_duplicate_candidates)
            if (( ${#dup_drives[@]} > 0 )); then
                echo ""
                ui_section "Clean up"
                printf '  %sMove the extra copies on one drive to its trash. Only copies that also exist on another online drive are touched.%s\n' "$UI_DIM" "$COLOR_RESET"
                local d_id d_label d_mp d_copies d_bytes i=0
                for (( i = 0; i < ${#dup_drives[@]} && i < 9; i++ )); do
                    IFS=$'\x1f' read -r d_id d_label d_mp d_copies d_bytes <<< "${dup_drives[$i]}"
                    ui_item $(( i + 1 )) "$d_label" "$d_copies cop$([[ $d_copies == 1 ]] && echo y || echo ies), $(format_bytes "$d_bytes") to reclaim"
                done
                ui_prompt "Pick a drive, or any other key to leave"
                local dup_pick
                ui_read_choice dup_pick
                if [[ "$dup_pick" =~ ^[1-9]$ ]] && (( dup_pick <= ${#dup_drives[@]} )); then
                    IFS=$'\x1f' read -r d_id d_label d_mp d_copies d_bytes <<< "${dup_drives[$(( dup_pick - 1 ))]}"
                    if [[ "$DRY_RUN" == true ]] || ui_confirm "Move $d_copies cop$([[ $d_copies == 1 ]] && echo y || echo ies) ($(format_bytes "$d_bytes")) on $d_label to its trash? The copies on other drives stay."; then
                        start_operation "Catalog: Duplicates to Trash ($d_label)"
                        catalog_trash_duplicates "$d_id"
                        end_operation
                    fi
                fi
            fi
            ui_pause
            return 0
            ;;
        5)
            # Catalog several drives or folders at once
            batch_catalog_interactive
            [[ $? -eq 2 ]] || ui_pause
            return 0
            ;;
        6)
            # Export catalog report
            _catalog_require_jq || { ui_pause; return 0; }
            show_screen "Export Catalog"
            local report_file export_kind
            read -r -n 1 -p "  Export as [r]eport, [c]sv or [j]son? (Enter = report): " export_kind
            echo ""
            case "$export_kind" in
                c|C) report_file="$(catalog_export_data csv)" ;;
                j|J) report_file="$(catalog_export_data json)" ;;
                *)   report_file="$(catalog_export_report)" ;;
            esac
            if [[ $? -eq 0 && -n "$report_file" ]]; then
                log_success "Exported to: $report_file"
            else
                log_error "Could not write the export"
            fi
            ui_pause
            return 0
            ;;
        7)
            # Catalog settings
            _draw_catalog_settings_picker() {
            show_screen "Catalog Settings"
            ui_section "Media Types to Catalog"
            print_toggle_setting "Videos" "$CATALOG_VIDEOS"
            print_toggle_setting "Images" "$CATALOG_IMAGES"
            print_toggle_setting "Audio" "$CATALOG_AUDIO"
            echo ""
            ui_section "Other Settings"
            print_toggle_setting "Include Metadata" "$CATALOG_INCLUDE_METADATA"
            print_toggle_setting "Include Hash" "$CATALOG_INCLUDE_HASH"
            ui_kv "Offline Retention" "$CATALOG_OFFLINE_RETENTION days"
            echo ""
            ui_item 1 "Toggle Video Cataloging"
            ui_item 2 "Toggle Image Cataloging"
            ui_item 3 "Toggle Audio Cataloging"
            ui_item 4 "Toggle Include Metadata"
            ui_item 5 "Toggle Include Hash"
            ui_item 6 "Set Offline Retention Days"
            echo ""
            ui_item B "Back" "" back
            ui_prompt
            }
            local setting_choice
            ui_pick setting_choice _draw_catalog_settings_picker || return 0

            case "$setting_choice" in
                ESC|b|B|q|Q) return 0 ;;
                1)
                    CATALOG_VIDEOS=$([[ "$CATALOG_VIDEOS" == true ]] && echo "false" || echo "true")
                    log_success "Video cataloging: $CATALOG_VIDEOS"
                    ;;
                2)
                    CATALOG_IMAGES=$([[ "$CATALOG_IMAGES" == true ]] && echo "false" || echo "true")
                    log_success "Image cataloging: $CATALOG_IMAGES"
                    ;;
                3)
                    CATALOG_AUDIO=$([[ "$CATALOG_AUDIO" == true ]] && echo "false" || echo "true")
                    log_success "Audio cataloging: $CATALOG_AUDIO"
                    ;;
                4)
                    if [[ "$CATALOG_INCLUDE_METADATA" == true ]]; then
                        CATALOG_INCLUDE_METADATA=false
                    else
                        CATALOG_INCLUDE_METADATA=true
                    fi
                    log_success "Metadata inclusion toggled"
                    ;;
                5)
                    if [[ "$CATALOG_INCLUDE_HASH" == true ]]; then
                        CATALOG_INCLUDE_HASH=false
                    else
                        CATALOG_INCLUDE_HASH=true
                    fi
                    log_success "Hash inclusion toggled"
                    ;;
                6)
                    ui_ask days "Enter offline retention days (0=forever)"
                    if [[ $days -ge 0 ]]; then
                        CATALOG_OFFLINE_RETENTION=$days
                        log_success "Offline retention set to: $days days"
                    fi
                    ;;
            esac
            ui_pause
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

# Handle catalog operations (using generic menu loop)
handle_catalog() {
    # Check if jq is available
    if ! command -v jq >/dev/null 2>&1; then
        log_error "jq is not installed. Please install it first:"
        echo "  sudo apt-get install jq"
        ui_pause
        return 1
    fi

    run_menu_loop show_catalog_menu _handle_catalog_choice true
}

# Handle utilities
# Choice handler for utilities menu
_handle_utilities_choice() {
    local choice="$1"
    case "$choice" in
        1)
            show_screen "Organize by Subfolder Names"
            echo "This feature will:"
            echo "  1. Scan a target folder for subfolders"
            echo "  2. Search for video files matching those subfolder names"
            echo "  3. Move matching files into their respective subfolders"
            echo "  4. Skip files in 'full' folders or already in place"
            echo ""
            ui_ask target_folder "Enter target folder with subfolders (or . for current)"
            target_folder="${target_folder:-.}"

            ui_ask search_path "Enter search path (or . for current, or enter for target)"
            search_path="${search_path:-$target_folder}"

            organize_by_subfolder_names "$target_folder" "$search_path"

            echo ""
            ui_pause
            return 0
            ;;
        2)
            clear
            list_undo_operations
            ui_pause
            return 0
            ;;
        3)
            clear
            undo_organize_operation
            echo ""
            ui_pause
            return 0
            ;;
        4)
            show_screen "Last 50 Log Entries"
            tail -n 50 "$LOG_FILE" 2>/dev/null || echo "No log entries found"
            ui_pause
            return 0
            ;;
        5)
            if command -v xdg-open &> /dev/null; then
                xdg-open "$LOG_DIR" 2>/dev/null
            elif command -v explorer.exe &> /dev/null; then
                explorer.exe "$(wslpath -w "$LOG_DIR")" 2>/dev/null
            else
                log_info "Log directory: $LOG_DIR"
            fi
            return 0
            ;;
        6)
            show_screen "Test Filename Transformation"
            ui_ask test_file "Enter filename to test"

            echo ""
            ui_kv "Original" "$test_file"

            local result=$(remove_dashes "$test_file")
            ui_kv "After dash removal" "$result"

            result=$(apply_bracket_notation "$result")
            ui_kv "After bracket notation" "$result"

            result=$(fix_bracket_spacing "$result")
            ui_kv "Final result" "$result"
            ui_pause
            return 0
            ;;
        7)
            show_screen "System Information"
            echo -e "${COLOR_BOLD}${COLOR_WHITE}Environment:${COLOR_RESET}"
            ui_kv "Script Version" "$SCRIPT_VERSION"
            ui_kv "Platform" "$OS_TYPE"
            ui_kv "Bash Version" "$BASH_VERSION"
            echo -e "  ${COLOR_CYAN}${SYMBOL_BULLET}${COLOR_RESET} OS: ${COLOR_WHITE}$(uname -s)${COLOR_RESET}"
            echo -e "  ${COLOR_CYAN}${SYMBOL_BULLET}${COLOR_RESET} Kernel: ${COLOR_WHITE}$(uname -r)${COLOR_RESET}"
            echo -e "  ${COLOR_CYAN}${SYMBOL_BULLET}${COLOR_RESET} Hostname: ${COLOR_WHITE}$(hostname)${COLOR_RESET}"
            echo -e "  ${COLOR_CYAN}${SYMBOL_BULLET}${COLOR_RESET} User: ${COLOR_WHITE}$(whoami)${COLOR_RESET}"
            echo ""
            echo -e "${COLOR_BOLD}${COLOR_WHITE}Directories:${COLOR_RESET}"
            echo -e "  ${COLOR_CYAN}${SYMBOL_BULLET}${COLOR_RESET} Working: ${COLOR_WHITE}$(pwd)${COLOR_RESET}"
            ui_kv "Logs" "$LOG_DIR"
            echo ""
            echo -e "${COLOR_BOLD}${COLOR_WHITE}Available Tools:${COLOR_RESET}"
            command -v jq &> /dev/null && echo -e "  ${COLOR_GREEN}${SYMBOL_CHECK}${COLOR_RESET} jq" || echo -e "  ${COLOR_RED}${SYMBOL_CROSS}${COLOR_RESET} jq"
            command -v sha256sum &> /dev/null && echo -e "  ${COLOR_GREEN}${SYMBOL_CHECK}${COLOR_RESET} sha256sum" || echo -e "  ${COLOR_RED}${SYMBOL_CROSS}${COLOR_RESET} sha256sum"
            command -v shasum &> /dev/null && echo -e "  ${COLOR_GREEN}${SYMBOL_CHECK}${COLOR_RESET} shasum" || echo -e "  ${COLOR_RED}${SYMBOL_CROSS}${COLOR_RESET} shasum"
            command -v ffprobe &> /dev/null && echo -e "  ${COLOR_GREEN}${SYMBOL_CHECK}${COLOR_RESET} ffprobe" || echo -e "  ${COLOR_RED}${SYMBOL_CROSS}${COLOR_RESET} ffprobe"
            command -v exiftool &> /dev/null && echo -e "  ${COLOR_GREEN}${SYMBOL_CHECK}${COLOR_RESET} exiftool" || echo -e "  ${COLOR_RED}${SYMBOL_CROSS}${COLOR_RESET} exiftool"
            command -v identify &> /dev/null && echo -e "  ${COLOR_GREEN}${SYMBOL_CHECK}${COLOR_RESET} identify (ImageMagick)" || echo -e "  ${COLOR_RED}${SYMBOL_CROSS}${COLOR_RESET} identify (ImageMagick)"
            command -v whisper &> /dev/null && echo -e "  ${COLOR_GREEN}${SYMBOL_CHECK}${COLOR_RESET} whisper" || echo -e "  ${COLOR_RED}${SYMBOL_CROSS}${COLOR_RESET} whisper"
            ui_pause
            return 0
            ;;
        8)
            clear
            local trash_days=""
            read -r -p "  Only delete trash at least this many days old (Enter = everything): " trash_days
            empty_trash "${trash_days:-0}"
            [[ $? -eq 2 ]] || ui_pause
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

# Handle utilities (using generic menu loop)
handle_utilities() {
    run_menu_loop show_utilities_menu _handle_utilities_choice false
}

# Choice handler for organize settings menu
_handle_organize_settings_choice() {
    local choice="$1"
    case "$choice" in
        1)
            echo ""
            ui_ask target_path "Enter default target folder path"
            if [[ -d "$target_path" ]]; then
                ORGANIZE_DEFAULT_TARGET="$target_path"
                log_success "Default target set to: $target_path"
            else
                log_warning "Path does not exist, but setting anyway: $target_path"
                ORGANIZE_DEFAULT_TARGET="$target_path"
            fi
            return 0
            ;;
        2)
            echo ""
            ui_ask search_path "Enter default search path"
            if [[ -d "$search_path" ]]; then
                ORGANIZE_DEFAULT_SEARCH="$search_path"
                log_success "Default search path set to: $search_path"
            else
                log_warning "Path does not exist, but setting anyway: $search_path"
                ORGANIZE_DEFAULT_SEARCH="$search_path"
            fi
            return 0
            ;;
        3)
            toggle_flag_with_log ORGANIZE_SHOW_PROGRESS "Progress display"
            return 0
            ;;
        4)
            toggle_flag_with_log ORGANIZE_LOG_OPERATIONS "Operation logging"
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

# Handle organize settings (using generic menu loop)
handle_organize_settings() {
    run_menu_loop show_organize_settings_menu _handle_organize_settings_choice false
}

# Choice handler for settings menu
_handle_settings_choice() {
    local choice="$1"
    case "$choice" in
        1)
            toggle_flag_with_log DRY_RUN "Dry run mode"
            return 0
            ;;
        2)
            toggle_flag_with_log VERBOSE "Verbose output"
            return 0
            ;;
        3)
            show_screen "Supported Video Extensions"
            for ext in "${DEFAULT_VIDEO_EXTENSIONS[@]}"; do
                echo "  ${SYMBOL_BULLET} .$ext"
            done
            ui_pause
            return 0
            ;;
        4)
            handle_granular_controls
            return 0
            ;;
        o|O)
            if [[ "${INCLUDE_ONLINE_ONLY:-false}" == true ]]; then INCLUDE_ONLINE_ONLY=false
            elif ui_confirm "Files that are only in Dropbox or OneDrive will be downloaded when they are read. Turn on?"; then INCLUDE_ONLINE_ONLY=true; fi
            return 0
            ;;
        t|T) run_menu_loop show_theme_menu _handle_theme_choice false; return 0 ;;
        c|C)
            if [[ "$(ui_pref covers)" == off ]]; then
                ui_pref_set covers on
                command -v chafa >/dev/null 2>&1 || { log_info "Pictures need chafa. Install it with: sudo apt install chafa"; ui_pause; }
            else ui_pref_set covers off; fi
            return 0
            ;;
        5)
            handle_organize_settings
            return 0
            ;;
        6)
            show_screen "Save Configuration"
            ui_ask profile_name "Enter profile name (default)"
            profile_name=${profile_name:-default}
            save_config "$profile_name"
            ui_pause
            return 0
            ;;
        7)
            show_screen "Load Configuration"
            list_config_profiles
            ui_ask profile_name "Enter profile name to load (default)"
            profile_name=${profile_name:-default}
            load_config "$profile_name"
            ui_pause
            return 0
            ;;
        8)
            show_screen "Configuration Profiles"
            list_config_profiles
            ui_pause
            return 0
            ;;
        9)
            show_screen "Delete Profile"
            list_config_profiles
            echo ""
            ui_ask profile_name "Enter profile name to delete"
            if [[ -n "$profile_name" ]]; then
                ui_confirm "Delete profile '$profile_name'?" || true
                if [[ $REPLY =~ ^[Yy]$ ]]; then
                    delete_config_profile "$profile_name"
                fi
            fi
            ui_pause
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

# Handle settings (using generic menu loop)
handle_settings() {
    run_menu_loop show_settings_menu _handle_settings_choice false
}

# Choice handler for granular controls menu
_handle_granular_controls_choice() {
    local choice="$1"
    case "$choice" in
        1)
            toggle_flag_with_log INTERACTIVE_CONFIRM "Per-file confirmation"
            return 0
            ;;
        2)
            toggle_flag_with_log SHOW_PREVIEW "Preview mode"
            return 0
            ;;
        3)
            toggle_flag_with_log STEP_BY_STEP "Step-by-step mode"
            return 0
            ;;
        4)
            show_screen "Configure Size Filter"
            ui_confirm "Enable size filter?" || true
            if [[ $REPLY =~ ^[Yy]$ ]]; then
                FILTER_BY_SIZE=true
                ui_ask FILTER_MIN_SIZE_MB "Minimum size in MB (0 for no minimum)"
                ui_ask FILTER_MAX_SIZE_MB "Maximum size in MB (0 for no maximum)"
                log_success "Size filter enabled: ${FILTER_MIN_SIZE_MB}MB - ${FILTER_MAX_SIZE_MB}MB"
            else
                FILTER_BY_SIZE=false
                log_success "Size filter disabled"
            fi
            ui_pause
            return 0
            ;;
        5)
            show_screen "Configure Date Filter"
            ui_confirm "Enable date filter?" || true
            if [[ $REPLY =~ ^[Yy]$ ]]; then
                FILTER_BY_DATE=true
                ui_ask FILTER_DAYS_OLD "Process files older than N days"
                log_success "Date filter enabled: ${FILTER_DAYS_OLD}+ days old"
            else
                FILTER_BY_DATE=false
                log_success "Date filter disabled"
            fi
            ui_pause
            return 0
            ;;
        6)
            show_screen "Configure Pattern Filter"
            ui_confirm "Enable pattern filter?" || true
            if [[ $REPLY =~ ^[Yy]$ ]]; then
                FILTER_BY_PATTERN=true
                ui_ask FILTER_PATTERN "Enter regex pattern"
                log_success "Pattern filter enabled: $FILTER_PATTERN"
            else
                FILTER_BY_PATTERN=false
                FILTER_PATTERN=""
                log_success "Pattern filter disabled"
            fi
            ui_pause
            return 0
            ;;
        7)
            toggle_flag_with_log ENABLE_UNDO "Undo system"
            return 0
            ;;
        8)
            clear
            list_undo_operations
            ui_pause
            return 0
            ;;
        9)
            clear
            undo_last_operation
            ui_pause
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

# Handle granular controls (using generic menu loop)
handle_granular_controls() {
    run_menu_loop show_granular_controls_menu _handle_granular_controls_choice false
}

# Choice handler for main menu
_handle_main_menu_choice() {
    local choice="$1"
    case "$choice" in
        1)
            handle_single_operations
            return 0
            ;;
        2)
            handle_subtitles
            return 0
            ;;
        3)
            handle_duplicates
            return 0
            ;;
        4)
            handle_catalog
            return 0
            ;;
        5)
            handle_utilities
            return 0
            ;;
        6)
            handle_settings
            return 0
            ;;
        7)
            handle_reddit
            return 0
            ;;
        8)
            handle_covers
            return 0
            ;;
        9)
            handle_junk
            return 0
            ;;
        l|L)
            handle_movies
            return 0
            ;;
        m|M)
            handle_music
            return 0
            ;;
        f|F)
            browse_directory
            return 0
            ;;
        d|D)
            toggle_flag DRY_RUN
            return 0
            ;;
        u|U)
            show_screen "Undo Last Change"
            undo_organize_operation
            ui_pause
            return 0
            ;;
        '?')
            ui_help show_main_menu
            return 0
            ;;
        q|Q)
            echo ""
            echo "Goodbye!"
            exit 0
            ;;
        *)
            log_error "Nothing on this menu has the key '$choice'. Press ? for help."
            if [[ -t 0 && -t 1 ]]; then ui_flash 2; fi
            return 0
            ;;
    esac
}

show_reddit_menu() {
    show_header

    ui_title "REDDIT IMAGE DOWNLOADER"
    ui_item 1 "Download Images from Subreddit"
    if reddit_api_configured; then
        ui_item 2 "Reddit API Setup" "API login saved: galleries, full speed"
    else
        ui_item 2 "Reddit API Setup" "Not set up: no galleries, slow"
    fi
    ui_item 3 "Download Several Subreddits" "One folder each, one results list"
    echo ""
    ui_section "Favourites"
    ui_item 4 "Update favourites" "Only what is new, $(reddit_favorites_list | wc -l | tr -d ' ') saved"
    ui_item 5 "Add favourites"
    ui_item 6 "Remove favourites"
    echo ""
    ui_item B "Back to Main Menu" "" back
    ui_prompt
}

_reddit_sort_menu() {
    show_header
    ui_title "WHICH POSTS?"
    ui_item 1 "Hot" "What is popular now"
    ui_item 2 "New" "Newest first"
    ui_item 3 "Top" "Best of a period you choose"
    ui_item 4 "Rising"
    ui_item 5 "Controversial" "Of a period you choose"
    echo ""
    ui_item B "Back" "" back
    ui_prompt
}

_reddit_time_menu() {
    show_header
    ui_title "FROM WHICH PERIOD?"
    ui_item 1 "Past hour"
    ui_item 2 "Today"
    ui_item 3 "This week"
    ui_item 4 "This month"
    ui_item 5 "This year"
    ui_item 6 "All time"
    echo ""
    ui_item B "Back" "" back
    ui_prompt
}

# Ask for the sort order and, where it matters, the period. Sets pick_sort and
# pick_time. Returns 1 when the user goes back.
_reddit_pick_sort() {
    local c
    pick_sort=hot; pick_time=""
    ui_pick c _reddit_sort_menu || return 1
    case "$c" in
        2) pick_sort=new ;; 3) pick_sort=top ;; 4) pick_sort=rising ;; 5) pick_sort=controversial ;;
        b|B|ESC) return 1 ;;
    esac
    [[ "$pick_sort" == top || "$pick_sort" == controversial ]] || return 0
    ui_pick c _reddit_time_menu || return 1
    case "$c" in
        1) pick_time=hour ;; 2) pick_time=day ;; 3) pick_time=week ;; 4) pick_time=month ;; 5) pick_time=year ;;
        b|B|ESC) return 1 ;; *) pick_time=all ;;
    esac
}

_handle_reddit_choice() {
    local choice="$1"
    case "$choice" in
        2)
            reddit_setup_interactive
            ui_pause
            return 0
            ;;
        1)
            show_screen "Reddit Image Downloader"
            if ! reddit_api_configured; then
                printf '  %sTip: Reddit API Setup (option 2) unlocks galleries and removes the one-request-a-minute limit.%s\n\n' "$UI_DIM" "$COLOR_RESET"
            fi
            ui_ask subreddit "Subreddit name (e.g. EarthPorn)"
            if [[ -z "$subreddit" ]]; then
                log_error "No subreddit specified"
                ui_pause
                return 0
            fi

            # "r/EarthPorn", "/r/EarthPorn/" and pasted reddit.com URLs all become EarthPorn;
            # anything else (a file path pasted by mistake, spaces, ...) is refused here,
            # before a folder is named after it
            local entered_name="$subreddit"
            subreddit="$(_reddit_normalize_name "$subreddit")"
            if ! _reddit_valid_name "$subreddit"; then
                log_error "\"${entered_name}\" is not a valid subreddit name (letters, numbers and underscores, 2-21 characters)"
                ui_pause
                return 0
            fi

            local pick_sort pick_time
            _reddit_pick_sort || return 0
            show_screen "r/${subreddit}, ${pick_sort}${pick_time:+ ($pick_time)}"

            local default_dir="$HOME/Pictures/reddit/${subreddit}"
            ui_ask output_dir "Output directory [${default_dir}]"
            [[ -z "$output_dir" ]] && output_dir="$default_dir"
            output_dir="${output_dir/#\~/$HOME}"

            ui_ask max_images "Max images to download [200]"
            [[ -z "$max_images" || ! "$max_images" =~ ^[0-9]+$ ]] && max_images=200

            echo ""
            start_operation "Reddit Download: r/${subreddit}"
            download_subreddit_images "$subreddit" "$output_dir" "$max_images" "$pick_sort" "$pick_time"
            end_operation
            ui_pause
            return 0
            ;;
        3)
            show_screen "Download Several Subreddits"
            ui_ask subreddits "Subreddits, separated by commas or spaces (e.g. EarthPorn, CityPorn)"
            if [[ -z "$subreddits" ]]; then
                log_error "No subreddits specified"
                ui_pause
                return 0
            fi
            local base_dir pick_sort pick_time
            _reddit_pick_sort || return 0
            show_screen "Download Several Subreddits, ${pick_sort}${pick_time:+ ($pick_time)}"
            ui_ask base_dir "Folder to put them in [$HOME/Pictures/reddit]"
            [[ -z "$base_dir" ]] && base_dir="$HOME/Pictures/reddit"
            base_dir="${base_dir/#\~/$HOME}"
            ui_ask max_images "Max items per subreddit [200]"
            [[ -z "$max_images" || ! "$max_images" =~ ^[0-9]+$ ]] && max_images=200
            echo ""
            start_operation "Reddit Download: several subreddits"
            download_subreddits_batch "$base_dir" "$max_images" "$subreddits" "$pick_sort" "$pick_time"
            end_operation
            ui_pause
            return 0
            ;;
        4)
            show_screen "Update Favourites"
            local base_dir
            if [[ -n "$(reddit_favorites_list)" ]]; then
                ui_ask base_dir "Folder they are in [$HOME/Pictures/reddit]"
                [[ -z "$base_dir" ]] && base_dir="$HOME/Pictures/reddit"
                base_dir="${base_dir/#\~/$HOME}"
            fi
            start_operation "Reddit: Update Favourites"
            reddit_update_favorites "$base_dir"
            end_operation
            ui_pause
            return 0
            ;;
        5|6)
            local how=add names
            [[ "$choice" == 6 ]] && how=remove
            show_screen "Favourite Subreddits"
            reddit_favorites_list | sed 's/^/  /'
            echo ""
            ui_ask names "Subreddits to $how, separated by commas or spaces"
            [[ -n "$names" ]] && { reddit_favorites_edit "$how" "$names"; ui_pause; }
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

handle_reddit() {
    run_menu_loop show_reddit_menu _handle_reddit_choice true
}

# Main interactive menu loop (simple number-based input)
interactive_menu() {
    local choice
    while true; do
        library_stats_refresh
        ui_draw show_main_menu
        ui_read_choice choice || { echo ""; exit 0; }
        [[ "$choice" == ESC ]] && continue
        _handle_main_menu_choice "$choice"
    done
}

# Module loaded successfully
return 0
