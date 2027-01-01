#!/bin/bash

################################################################################
#
# VIDEO MANAGER ULTIMATE - HEALTH RESULTS MODULE
#
# Go through what the library health check found, one video at a time: play it, show it
# in its folder, move it to the trash, put another file in its place, or keep it.
#
# library_health (movies.sh) saves its findings with the size and date of each file. A
# file that has changed since is left out here, and every video is checked again when it
# is opened: a drive that drops out makes good videos look broken.
#
# Dependencies: core.sh, platform.sh, movies.sh, theme.sh
# Module: health.sh
#
################################################################################

HEALTH_ROOT=""; HEALTH_WHEN=""     # the folder that was checked, and when
HEALTH_LAST=""                     # the file the findings are kept in
declare -ga HEALTH_ITEMS=()        # KIND, "SIZE MTIME", path below HEALTH_ROOT, INFO; \x1f between
declare -gA HEALTH_STAT=()         # path -> "SIZE MTIME"
HEALTH_GONE=0                      # findings left out because the file moved or changed

HEALTH_KIND=""                     # what is on screen: bad, short, dup, low or part
declare -ga HEALTH_LIST=()         # the items of that kind, as indexes of HEALTH_ITEMS
HEALTH_PAGE=0; HEALTH_I=0
HEALTH_REL=""; HEALTH_INFO=""; HEALTH_ID=""   # the video on screen
HEALTH_NOW=""; HEALTH_NOW_STATE=""; HEALTH_NOW_H=0
HEALTH_NOTE=""                     # shown once, above the choices

# ── The findings ─────────────────────────────────────────────────────────────

_health_file() { printf '%s' "${HEALTH_LAST:-${LOG_DIR:-$HOME/.video-manager-logs}/health-reports/last-results}"; }

# Look up the size and date of the files $@ (missing ones are left out) in HEALTH_STAT
_health_stat_all() {
    local line size mtime
    local -a how=(-c '%s %Y %n')
    stat -c %s / >/dev/null 2>&1 || how=(-f '%z %m %N')      # macOS
    HEALTH_STAT=()
    (( $# > 0 )) || return 0
    while IFS= read -r line; do
        size="${line%% *}"; line="${line#* }"; mtime="${line%% *}"
        HEALTH_STAT["${line#* }"]="$size $mtime"
    done < <(printf '%s\0' "$@" | xargs -0 stat "${how[@]}" -- 2>/dev/null)
}

# Keep the findings of a check of MOVIE_ROOT. Each argument is KIND, path and INFO with
# \x1f between them; INFO is the resolution (low) or the other copy (dup).
_health_save() {
    local entry kind rel info id
    local -a paths=()
    HEALTH_ROOT="$MOVIE_ROOT"; HEALTH_WHEN="$(date '+%Y-%m-%d %H:%M')"
    HEALTH_ITEMS=()
    for entry in "$@"; do entry="${entry#*$'\x1f'}"; paths+=("$HEALTH_ROOT/${entry%$'\x1f'*}"); done
    _health_stat_all "${paths[@]}"
    for entry in "$@"; do
        [[ "$entry" == *$'\n'* ]] && continue
        IFS=$'\x1f' read -r kind rel info <<< "$entry"
        id="${HEALTH_STAT["$HEALTH_ROOT/$rel"]:-}"
        [[ -n "$id" ]] && HEALTH_ITEMS+=("$kind"$'\x1f'"$id"$'\x1f'"$rel"$'\x1f'"$info")
    done
    { printf '%s\x1f%s\n' "$HEALTH_ROOT" "$HEALTH_WHEN"
      (( ${#HEALTH_ITEMS[@]} == 0 )) || printf '%s\n' "${HEALTH_ITEMS[@]}"; } > "$(_health_file)" 2>/dev/null
}

# Is the folder that was checked there? Not when its drive is unplugged.
_health_online() { [[ -n "$HEALTH_ROOT" && -d "$HEALTH_ROOT" && -z "$(unmounted_windows_drive "$HEALTH_ROOT")" ]]; }

# Read the findings of the last check. Returns 1 when there are none, 2 when the drive is away.
_health_load() {
    local file entry kind id rel info
    local -a all=() paths=()
    HEALTH_ITEMS=(); HEALTH_GONE=0
    file="$(_health_file)"
    [[ -s "$file" ]] || return 1
    { IFS=$'\x1f' read -r HEALTH_ROOT HEALTH_WHEN; mapfile -t all; } < "$file"
    _health_online || return 2
    for entry in "${all[@]}"; do
        IFS=$'\x1f' read -r kind id rel info <<< "$entry"
        paths+=("$HEALTH_ROOT/$rel"); [[ "$kind" == dup ]] && paths+=("$HEALTH_ROOT/$info")
    done
    _health_stat_all "${paths[@]}"
    for entry in "${all[@]}"; do
        IFS=$'\x1f' read -r kind id rel info <<< "$entry"
        if [[ "${HEALTH_STAT["$HEALTH_ROOT/$rel"]:-}" != "$id" ]] ||
           [[ "$kind" == dup && -z "${HEALTH_STAT["$HEALTH_ROOT/$info"]:-}" ]]; then
            HEALTH_GONE=$(( HEALTH_GONE + 1 )); continue
        fi
        HEALTH_ITEMS+=("$entry")
    done
    return 0
}

# Fill HEALTH_LIST with the items of HEALTH_KIND
_health_list() {
    local i
    HEALTH_LIST=()
    for i in "${!HEALTH_ITEMS[@]}"; do [[ "${HEALTH_ITEMS[$i]}" == "$HEALTH_KIND"$'\x1f'* ]] && HEALTH_LIST+=("$i"); done
    return 0
}

# In the saved findings, put $2 in the place of line $1, or drop that line without a $2
_health_saved_line() {
    local file line
    file="$(_health_file)"
    [[ -w "$file" ]] || return 0
    while IFS= read -r line; do
        [[ "$line" == "$1" ]] && { [[ -n "${2:-}" ]] || continue; line="$2"; }
        printf '%s\n' "$line" || return 1
    done < "$file" > "$file.new" && mv -f -- "$file.new" "$file"
}

# Drop the file $1 from the findings on screen: it is gone from its place. $2 is the copy
# that is left, which other copies are compared with from now on, also in the saved
# findings. The file itself stays in those: it is back on the list after an undo.
_health_forget() {
    local entry kind id rel info
    local -a keep=()
    for entry in "${HEALTH_ITEMS[@]}"; do
        IFS=$'\x1f' read -r kind id rel info <<< "$entry"
        [[ "$rel" == "$1" ]] && continue
        if [[ "$kind" == dup && "$info" == "$1" ]]; then
            [[ -z "${2:-}" || "$rel" == "$2" ]] && continue
            _health_saved_line "$entry" "$kind"$'\x1f'"$id"$'\x1f'"$rel"$'\x1f'"$2"
            entry="$kind"$'\x1f'"$id"$'\x1f'"$rel"$'\x1f'"$2"
        fi
        keep+=("$entry")
    done
    HEALTH_ITEMS=("${keep[@]}")
    _health_list
}

# Take only finding HEALTH_I of the list off the screen
_health_remove() {
    unset "HEALTH_ITEMS[${HEALTH_LIST[$HEALTH_I]}]"
    HEALTH_ITEMS=("${HEALTH_ITEMS[@]}")
    _health_list
}

# The video on screen is fine as it is: drop this finding, also from the saved ones
_health_keep() {
    _health_saved_line "${HEALTH_ITEMS[${HEALTH_LIST[$HEALTH_I]}]}"
    _health_remove
}

# ── What can be done with a video ────────────────────────────────────────────

# Is $1 still the file that was checked?
_health_same() {
    _health_stat_all "$HEALTH_ROOT/$HEALTH_REL"
    [[ "${HEALTH_STAT["$HEALTH_ROOT/$HEALTH_REL"]:-}" == "$HEALTH_ID" ]]
}

# Describe the video $1 in HEALTH_NOW, its state in HEALTH_NOW_STATE (ok, short,
# unreadable; online or empty when it was not looked at) and its height in HEALTH_NOW_H
_health_describe() {
    local w h state dur
    HEALTH_NOW=""; HEALTH_NOW_STATE=""; HEALTH_NOW_H=0
    if is_online_only "$1"; then HEALTH_NOW="online only, so not looked at"; HEALTH_NOW_STATE=online; return; fi
    command -v ffprobe >/dev/null 2>&1 && command -v ffmpeg >/dev/null 2>&1 || return 0
    read -r w h state dur < <(_health_probe "$1")
    HEALTH_NOW_STATE="$state"; HEALTH_NOW_H="$h"
    if [[ "$state" == unreadable ]]; then HEALTH_NOW="cannot be read"; return; fi
    HEALTH_NOW="${w}x$h"
    [[ "$dur" =~ ^[0-9]+$ ]] && (( dur >= 60 )) && HEALTH_NOW+=", $(( dur / 60 )) min"
    [[ "$state" == short ]] && HEALTH_NOW+=", nothing to see near the end"
    return 0
}

# Get video HEALTH_I of the list ready to show, dropping ones that moved or changed.
# Returns 1 when there are no more.
_health_look() {
    while (( HEALTH_I < ${#HEALTH_LIST[@]} )); do
        IFS=$'\x1f' read -r _ HEALTH_ID HEALTH_REL HEALTH_INFO <<< "${HEALTH_ITEMS[${HEALTH_LIST[$HEALTH_I]}]}"
        if ! _health_same || [[ "$HEALTH_KIND" == dup && ! -f "$HEALTH_ROOT/$HEALTH_INFO" ]]; then
            if ! _health_online; then log_error "The drive is gone: $HEALTH_ROOT"; ui_pause; return 1; fi
            HEALTH_NOTE="Left out, because it moved or changed since: ${HEALTH_REL##*/}"
            _health_remove; continue
        fi
        HEALTH_NOW=""; HEALTH_NOW_STATE=""
        if [[ "$HEALTH_KIND" != dup ]]; then
            printf '\n  %sLooking at %s...%s\n' "$UI_DIM" "${HEALTH_REL##*/}" "$COLOR_RESET"
            _health_describe "$HEALTH_ROOT/$HEALTH_REL"
        fi
        return 0
    done
    return 1
}

# Move the file $1 (path below HEALTH_ROOT) to the trash, as an operation of its own to undo
_health_trash() {
    CURRENT_OPERATION="Library health: to the trash"; UNDO_CURRENT_LOG=""
    if ! trash_file "$HEALTH_ROOT/$1" "$HEALTH_ROOT" "$(date +%Y%m%d-%H%M%S)"; then
        log_error "Could not move it to the trash. Is it still open in a player, or the drive read-only?"
        return 1
    fi
    log_message "SUCCESS" "Moved to trash: $HEALTH_ROOT/$1"
    HEALTH_NOTE="Moved to the trash: ${1##*/}. $(_health_undo_hint)"
}
_health_undo_hint() {
    if [[ "${ENABLE_UNDO:-true}" == true ]]; then echo "U on the main menu puts it back."
    else echo "Undo is off, but it is still in $VMGR_TRASH_DIR."; fi
}

# Trash one of two copies, $1, when it really is the same as the other one, $2
_health_trash_copy() {
    local gone="$HEALTH_ROOT/$1" stays="$HEALTH_ROOT/$2"
    if [[ ! -f "$gone" || ! -f "$stays" ]]; then log_warning "One copy is not there any more, so the other is left alone"; return 1; fi
    if is_online_only "$gone" || is_online_only "$stays"; then
        log_warning "One copy is online only now. Comparing them would download it, so both are left alone"; return 1
    fi
    if [[ "$gone" -ef "$stays" ]]; then
        log_warning "These are two names of one file, so this would free no space. Both are left alone"; return 1
    fi
    log_info "Comparing the two copies from start to end ($(format_bytes "${HEALTH_ID% *}"))..."
    if ! cmp -s -- "$gone" "$stays"; then
        log_warning "They are not the same after all, so both are left alone"; return 1
    fi
    _health_trash "$1"
}

# A path as typed or dragged into the window: quotes, a Windows path, ~ or \ before spaces
_health_typed_path() {
    local p="$1"
    p="${p#"${p%%[![:space:]]*}"}"; p="${p%"${p##*[![:space:]]}"}"
    [[ "$p" == \'*\' && ${#p} -gt 2 ]] && p="${p:1:${#p}-2}"
    p="$(convert_to_wsl_path "$p")"
    [[ "$p" == "~/"* ]] && p="$HOME/${p:2}"
    [[ ! -e "$p" && "$p" == *\\* && -e "${p//\\/}" ]] && p="${p//\\/}"
    printf '%s' "$p"
}

# Put the video $1 in the place of the one on screen, under its name. The old one goes to
# the trash, and one undo puts both back. The new file is brought next to the old one
# first: until it is there in full, nothing has changed.
_health_replace() {
    local new="$1" old="$HEALTH_ROOT/$HEALTH_REL" ext final tmp rc was="$HEALTH_NOW" was_h="$HEALTH_NOW_H"
    if [[ ! -f "$new" ]]; then log_error "There is no such file: $new"; return 1; fi
    if ! is_video_file "$new"; then log_error "That is not a video: ${new##*/}"; return 1; fi
    if [[ "$new" -ef "$old" ]]; then log_error "That is the same file"; return 1; fi
    ext="${new##*.}"; final="${old%.*}.$ext"
    if [[ "$final" != "$old" && -e "$final" && ! "$final" -ef "$old" ]]; then log_error "This name is taken: ${final##*/}"; return 1; fi
    if is_online_only "$new" && ! ui_confirm "The new file is online only. Download it?"; then return 1; fi

    log_info "Looking at the new file..."
    INCLUDE_ONLINE_ONLY=true _health_describe "$new"
    echo ""
    ui_kv "Now" "$(format_bytes "${HEALTH_ID% *}")${was:+, $was}"
    ui_kv "New" "$(format_bytes "$(get_file_size "$new")")${HEALTH_NOW:+, $HEALTH_NOW}"
    [[ "$HEALTH_NOW_STATE" == unreadable || "$HEALTH_NOW_STATE" == short ]] && log_warning "The new file looks damaged too"
    [[ "$HEALTH_KIND" == low ]] && (( HEALTH_NOW_H <= was_h )) && log_warning "The new file has no higher resolution"
    HEALTH_NOW="$was"; HEALTH_NOW_H="$was_h"
    if [[ "$DRY_RUN" == true ]]; then log_info "[DRY RUN] Would move it here as ${final##*/}, and the old one to the trash"; return 1; fi
    ui_confirm "Move the new file here as ${final##*/}, and the old one to the trash?" || return 1

    _health_same || { log_error "The old file has changed meanwhile, so it is left alone"; return 1; }
    tmp="${old%/*}/.vmgr-new-$$.$ext"
    log_info "Moving it into place..."
    ( trap 'exit 130' INT TERM; mv -- "$new" "$tmp" 2>/dev/null ); rc=$?
    if (( rc != 0 )); then
        if [[ -e "$new" ]]; then rm -f -- "$tmp"
        elif [[ -e "$tmp" ]] && ! mv -- "$tmp" "$new" 2>/dev/null; then    # stopped just after the move
            log_error "Stopped. The old file is untouched, and the new one is now here: $tmp"; return 1
        fi
        log_error "Could not move the new file, so nothing has changed. Is there room on the drive?"; return 1
    fi
    if ! _health_trash "$HEALTH_REL"; then
        mv -- "$tmp" "$new" 2>/dev/null || log_error "The new file is now here: $tmp"
        return 1
    fi
    if ! mv -- "$tmp" "$final" 2>/dev/null; then
        log_error "The old file is in the trash, but the new one could not get its name. It is here: $tmp"; return 1
    fi
    undo_record "$new" "$final"
    log_message "SUCCESS" "Replaced: $old with $new"
    HEALTH_NOTE="Replaced: ${final##*/}. $(_health_undo_hint)"
}

# ── Screens ──────────────────────────────────────────────────────────────────

_health_title() {
    case "$1" in
        bad) echo "Cannot be read" ;; short) echo "May be cut short" ;;
        dup) echo "Likely duplicates" ;; low) echo "Low resolution" ;;
        part) echo "Unfinished downloads" ;;
    esac
}

_health_note() { [[ -z "$HEALTH_NOTE" ]] || printf '  %s%s%s %s\n\n' "$UI_OK" "$SYMBOL_CHECK" "$COLOR_RESET" "$HEALTH_NOTE"; }

show_health_menu() {
    show_header
    ui_title "FIX WHAT LIBRARY HEALTH FOUND"
    _health_note
    local kind n=0 key=0 root
    _ui_measure
    _ui_short_path "$HEALTH_ROOT" $(( UI_W - 26 )) root
    ui_kv "Folder" "$root"
    ui_kv "Checked" "$HEALTH_WHEN"
    (( HEALTH_GONE > 0 )) && ui_kv "Left out" "$HEALTH_GONE that moved or changed since"
    echo ""
    for kind in bad short dup low part; do
        key=$(( key + 1 ))
        n="$(printf '%s\n' "${HEALTH_ITEMS[@]}" | grep -ac "^$kind"$'\x1f')"
        (( n > 0 )) && ui_item "$key" "$(_health_title "$kind")" "$(plural "$n" video)"
    done
    (( ${#HEALTH_ITEMS[@]} == 0 )) && printf '  %s\n' "Nothing left to fix."
    echo ""
    ui_item B "Back" "" back
    ui_prompt
}

_handle_health_choice() {
    local kinds=(bad short dup low part)
    HEALTH_NOTE=""
    case "$1" in
        [1-5])
            HEALTH_KIND="${kinds[$(( $1 - 1 ))]}"; HEALTH_PAGE=0
            _health_list
            (( ${#HEALTH_LIST[@]} > 0 )) || return 2
            run_menu_loop show_health_list _handle_health_list false
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

# One kind of finding, nine videos at a time
show_health_list() {
    show_header
    local title i from=$(( HEALTH_PAGE * 9 )) pages=$(( (${#HEALTH_LIST[@]} + 8) / 9 )) rel info label
    title="$(_health_title "$HEALTH_KIND")"
    ui_title "${title^^} (${#HEALTH_LIST[@]})"
    _health_note
    _ui_measure
    for (( i = from; i < from + 9 && i < ${#HEALTH_LIST[@]}; i++ )); do
        IFS=$'\x1f' read -r _ _ rel info <<< "${HEALTH_ITEMS[${HEALTH_LIST[$i]}]}"
        [[ "$HEALTH_KIND" == low ]] && info=" ($info)" || info=""
        _ui_short_path "$rel" $(( UI_W - 8 - ${#info} )) label
        ui_item $(( i - from + 1 )) "$label$info"
    done
    echo ""
    if (( pages > 1 )); then
        ui_section "Page $(( HEALTH_PAGE + 1 )) of $pages"
        (( HEALTH_PAGE + 1 < pages )) && ui_item N "Next page"
        (( HEALTH_PAGE > 0 )) && ui_item P "Previous page"
    fi
    ui_item B "Back" "" back
    ui_prompt
}

_handle_health_list() {
    local n=$(( HEALTH_PAGE * 9 ))
    HEALTH_NOTE=""
    case "$1" in
        [1-9])
            HEALTH_I=$(( n + $1 - 1 ))
            (( HEALTH_I < ${#HEALTH_LIST[@]} )) || return 2
            _health_look && run_menu_loop show_health_video _handle_health_video false
            (( ${#HEALTH_LIST[@]} > 0 )) || return 1
            # stay on the page with the video that was on screen last
            (( HEALTH_I >= ${#HEALTH_LIST[@]} )) && HEALTH_I=$(( ${#HEALTH_LIST[@]} - 1 ))
            HEALTH_PAGE=$(( HEALTH_I / 9 ))
            return 0
            ;;
        n|N) (( n + 9 < ${#HEALTH_LIST[@]} )) || return 2; HEALTH_PAGE=$(( HEALTH_PAGE + 1 )); return 0 ;;
        p|P) (( HEALTH_PAGE > 0 )) || return 2; HEALTH_PAGE=$(( HEALTH_PAGE - 1 )); return 0 ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

show_health_video() {
    show_header
    local title path when=""
    title="$(_health_title "$HEALTH_KIND")"
    ui_title "${title^^} ($(( HEALTH_I + 1 )) of ${#HEALTH_LIST[@]})"
    _health_note
    _ui_measure
    printf -v when '%(%Y-%m-%d)T' "${HEALTH_ID#* }" 2>/dev/null || when=""
    if [[ "$HEALTH_KIND" == dup ]]; then
        _ui_short_path "$HEALTH_REL" $(( UI_W - 26 )) path; ui_kv "Copy 1" "$path"
        _ui_short_path "$HEALTH_INFO" $(( UI_W - 26 )) path; ui_kv "Copy 2" "$path"
        ui_kv "Size of each" "$(format_bytes "${HEALTH_ID% *}")"
        echo ""
        ui_item P "Play it"
        ui_item O "Show copy 1 in its folder"
        ui_item 1 "Copy 1 to the trash" "Compares them completely first"
        ui_item 2 "Copy 2 to the trash" "Compares them completely first"
        ui_item K "Keep both" "Takes them off this list"
    else
        printf '  %s%s%s\n' "$COLOR_BOLD" "${HEALTH_REL##*/}" "$COLOR_RESET"
        path="$HEALTH_ROOT/$HEALTH_REL"; _ui_short_path "${path%/*}" $(( UI_W - 26 )) path
        ui_kv "Folder" "$path"
        ui_kv "Size" "$(format_bytes "${HEALTH_ID% *}")${when:+, from $when}"
        [[ -n "$HEALTH_NOW" ]] && ui_kv "Checked just now" "$HEALTH_NOW"
        [[ "$HEALTH_KIND" == part && "$HEALTH_NOW_STATE" != ok ]] &&
            printf '  %s%s%s\n' "$UI_WARN" "Parts of it are still blank. Let the download finish, then check again." "$COLOR_RESET"
        [[ "$HEALTH_KIND" != low && "$HEALTH_NOW_STATE" == ok ]] &&
            printf '  %s%s%s\n' "$UI_OK" "It reads fine this time, so the drive may have dropped out before." "$COLOR_RESET"
        echo ""
        ui_item P "Play it"
        ui_item O "Show it in its folder"
        ui_item T "Move it to the trash" "Undo puts it back"
        ui_item R "Replace it" "With a better copy you have"
        ui_item K "Keep it" "Takes it off this list"
    fi
    echo ""
    (( HEALTH_I + 1 < ${#HEALTH_LIST[@]} )) && ui_item N "Next video"
    ui_item B "Back to the list" "" back
    ui_prompt
}

# After a video was dealt with: on to the next, which has moved into its place in the list
_health_done() {
    unset "UI_MENU_LAST[show_health_video]"
    _health_look
}

_handle_health_video() {
    local rel="$HEALTH_REL" gone stays typed
    HEALTH_NOTE=""
    case "$1" in
        p|P)
            if open_on_desktop "$HEALTH_ROOT/$rel"; then HEALTH_NOTE="Opened in your player"
            else log_error "Could not open it: $HEALTH_ROOT/$rel"; ui_pause; fi
            return 0
            ;;
        o|O)
            if open_on_desktop "$HEALTH_ROOT/$rel" folder; then HEALTH_NOTE="Opened its folder"
            else log_error "Could not open its folder: $HEALTH_ROOT/${rel%/*}"; ui_pause; fi
            return 0
            ;;
        t|T|1|2)
            gone="$rel"; stays=""
            if [[ "$HEALTH_KIND" == dup ]]; then
                case "$1" in 1) stays="$HEALTH_INFO" ;; 2) gone="$HEALTH_INFO"; stays="$rel" ;; *) return 2 ;; esac
            elif [[ "$1" == [12] ]]; then return 2; fi
            if [[ "$DRY_RUN" == true ]]; then HEALTH_NOTE="[DRY RUN] Would move to the trash: ${gone##*/}"; return 0; fi
            ui_confirm "Move ${stays:+copy $1, }${gone##*/}${stays:+,} to the trash?" || return 0
            if ! _health_same; then log_error "The file has changed meanwhile, so it is left alone"; ui_pause; return 0; fi
            if [[ -n "$stays" ]]; then _health_trash_copy "$gone" "$stays"; else _health_trash "$gone"; fi || { ui_pause; return 0; }
            _health_forget "$gone" "$stays"
            _health_done || return 1
            return 0
            ;;
        r|R)
            [[ "$HEALTH_KIND" == dup ]] && return 2
            echo ""
            ui_ask typed "Drag the new video into this window, or type its path (Enter cancels):"
            [[ -n "$typed" ]] || return 0
            if ! _health_replace "$(_health_typed_path "$typed")"; then ui_pause; return 0; fi
            _health_forget "$rel"
            _health_done || return 1
            return 0
            ;;
        k|K)
            _health_keep
            HEALTH_NOTE="Kept: ${rel##*/}"
            _health_done || return 1
            return 0
            ;;
        n|N)
            HEALTH_I=$(( HEALTH_I + 1 ))
            _health_look || return 1
            return 0
            ;;
        b|B) return 1 ;;
        *) return 2 ;;
    esac
}

# Go through the findings of the last check
handle_health_fix() {
    local rc
    HEALTH_NOTE=""
    _health_load; rc=$?
    case $rc in
        1) echo ""; log_info "Nothing to go through yet. Run Library health (4) first"; ui_pause; return 0 ;;
        2) echo ""; log_error "This folder is not there now: $HEALTH_ROOT. Is the drive connected?"; ui_pause; return 0 ;;
    esac
    run_menu_loop show_health_menu _handle_health_choice false
}

# Module loaded successfully
return 0
