#!/usr/bin/env bash
#
# VIDEO MANAGER ULTIMATE - DIRECTORY BROWSER MODULE
# Arrow-key directory picker with folder previews, recent directories, and
# tab-completed path entry. Falls back to a plain prompt when not on a TTY.
#
# Dependencies: core.sh (colors), theme.sh (frame and hint helpers),
#               utils.sh (is_video_file, validate_directory)
#

BROWSER_RECENT_FILE="${BROWSER_RECENT_FILE:-$HOME/.video-manager-recent-dirs}"
BROWSER_RECENT_MAX=10
_BROWSER_REV=$'\033[7m'

################################################################################
# DATA HELPERS
################################################################################

# Print subdirectory names of $1 (one per line, case-insensitive sort).
# $2 = 1 to include hidden directories. Symlinks (and Windows junctions, which
# WSL reports as symlinks) are skipped: they only duplicate other folders.
# Uses one find call instead of a stat per entry: on network mounts (9p/SMB
# under WSL) each stat costs ~0.3 s, which made large folders look hung.
# find -type d does not match symlinks, so they drop out here.
browser_list_subdirs() {
    local dir="${1%/}" show_hidden="${2:-0}" entry
    find "$dir" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | while IFS= read -r entry; do
        entry="${entry##*/}"
        [[ "$show_hidden" != "1" && "$entry" == .* ]] && continue
        echo "$entry"
    done | LC_ALL=C sort -f
}

# Print the number of video files directly inside $1.
browser_count_videos() {
    local n=0
    while IFS= read -r _; do n=$(( n + 1 )); done < <(browser_list_videos "$1")
    echo "$n"
}

# Print names of video files directly inside $1 (one per line, sorted).
browser_list_videos() {
    local dir="${1%/}" f
    find "$dir" -mindepth 1 -maxdepth 1 -type f 2>/dev/null | while IFS= read -r f; do
        is_video_file "$f" && echo "${f##*/}"
    done | LC_ALL=C sort -f
}

# Print recent directories, most recent first, skipping ones that no longer exist.
browser_recent_list() {
    [[ -f "$BROWSER_RECENT_FILE" ]] || return 0
    local d
    while IFS= read -r d; do
        [[ -n "$d" && -d "$d" ]] && echo "$d"
    done < "$BROWSER_RECENT_FILE"
    return 0
}

# Record $1 as the most recently used directory (deduplicated, capped).
browser_recent_add() {
    local dir="$1" tmp
    [[ -n "$dir" ]] || return 0
    tmp="$(mktemp 2>/dev/null)" || return 0
    {
        echo "$dir"
        browser_recent_list | grep -Fxv -- "$dir" || true
    } | head -n "$BROWSER_RECENT_MAX" > "$tmp"
    mv "$tmp" "$BROWSER_RECENT_FILE" 2>/dev/null || rm -f "$tmp"
    return 0
}

################################################################################
# LISTING CACHE
################################################################################
# Directory listings are cached per (directory, hidden-flag) and validated
# against the directory's mtime, so revisiting a folder or moving the cursor
# over it costs one stat instead of a re-scan. Entries are filled in the
# current shell (never inside $(...)) so the cache survives between calls.

BROWSER_CACHE_MAX=200
declare -gA BROWSER_CACHE_MTIME=()
declare -gA BROWSER_CACHE_SUBS=()
declare -gA BROWSER_CACHE_VIDS=()
BROWSER_CACHE_HITS=0
BROWSER_CACHE_MISSES=0
BROWSER_SUBS=()
BROWSER_VIDS=()

# Drop every cached listing (used by the browser's refresh key).
browser_cache_clear() {
    BROWSER_CACHE_MTIME=()
    BROWSER_CACHE_SUBS=()
    BROWSER_CACHE_VIDS=()
}

# Print $1's modification time in epoch seconds (GNU stat, then BSD stat).
_browser_mtime() {
    stat -L -c %Y "$1" 2>/dev/null || stat -L -f %m "$1" 2>/dev/null
}

# Read directory $1 once and print it for _browser_store: "m<mtime>", then "d<name>" per
# subfolder ($2 = 1: hidden ones too) and "v<name>" per video, all in one go.
# GNU find tells folders and files apart without asking the drive about each entry.
_browser_scan() {
    local dir="${1%/}" hidden="${2:-0}" mtime list line
    mtime="$(_browser_mtime "${dir:-/}")"
    list="$(
        if find "${dir:-/}" -maxdepth 0 -printf '' 2>/dev/null; then
            find "${dir:-/}" -mindepth 1 -maxdepth 1 \( -type d -printf 'd%f\n' -o -type f -printf 'f%f\n' \) 2>/dev/null
        else
            find "${dir:-/}" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sed 's|^.*/|d|'
            find "${dir:-/}" -mindepth 1 -maxdepth 1 -type f 2>/dev/null | sed 's|^.*/|f|'
        fi | while IFS= read -r line; do
            case "$line" in
                d.*) [[ "$hidden" == 1 ]] && printf '%s\n' "$line" ;;
                d*)  printf '%s\n' "$line" ;;
                f*)  is_video_file "${line:1}" && printf 'v%s\n' "${line:1}" ;;
            esac
        done | LC_ALL=C sort -f
    )"
    printf 'm%s\n%s\n' "$mtime" "$list"
}

# Put what _browser_scan prints (on stdin) in the cache under key $1
_browser_store() {
    local line mtime="" subs="" vids=""
    while IFS= read -r line; do
        case "$line" in
            m*) mtime="${line:1}" ;;
            d*) subs+="${subs:+$'\n'}${line:1}" ;;
            v*) vids+="${vids:+$'\n'}${line:1}" ;;
        esac
    done
    (( ${#BROWSER_CACHE_MTIME[@]} >= BROWSER_CACHE_MAX )) && browser_cache_clear
    BROWSER_CACHE_SUBS[$1]="$subs"
    BROWSER_CACHE_VIDS[$1]="$vids"
    # No mtime (stat failed) means never trust the entry on the next call
    BROWSER_CACHE_MTIME[$1]="$mtime"
}

# A preview is read in the background, so that keys keep working meanwhile.
# _BROWSER_BG_KEY is the cache key being read, empty when there is none.
_BROWSER_BG_KEY=""; _BROWSER_BG_FD=""; _BROWSER_BG_PID=""
_browser_bg_start() {
    _browser_bg_stop
    exec {_BROWSER_BG_FD}< <(_browser_scan "$1" "$2" </dev/null 2>/dev/null)
    _BROWSER_BG_PID=$!
    _BROWSER_BG_KEY="$1|$2"
}
_browser_bg_ready() { IFS= read -r -t 0 -u "$_BROWSER_BG_FD" 2>/dev/null; }
# Waits for the rest, if any
_browser_bg_collect() {
    _browser_store "$_BROWSER_BG_KEY" <&"$_BROWSER_BG_FD"
    exec {_BROWSER_BG_FD}<&-
    _BROWSER_BG_KEY=""
}
_browser_bg_stop() {
    [[ -n "$_BROWSER_BG_KEY" ]] || return 0
    exec {_BROWSER_BG_FD}<&-
    kill "$_BROWSER_BG_PID" 2>/dev/null
    _BROWSER_BG_KEY=""
}

# Fill BROWSER_SUBS (subfolder names) and BROWSER_VIDS (video file names) for
# directory $1; $2 = 1 to include hidden folders. Served from cache when the
# directory's mtime is unchanged; with $3 = 1 without asking the drive at all.
browser_dir_entries() {
    local dir="$1" hidden="${2:-0}" key mtime
    key="$dir|$hidden"
    if [[ "${3:-0}" == 1 ]]; then mtime="${BROWSER_CACHE_MTIME[$key]-}"; else mtime="$(_browser_mtime "$dir")"; fi

    if [[ -n "$mtime" && "${BROWSER_CACHE_MTIME[$key]-}" == "$mtime" ]]; then
        BROWSER_CACHE_HITS=$(( BROWSER_CACHE_HITS + 1 ))
    else
        BROWSER_CACHE_MISSES=$(( BROWSER_CACHE_MISSES + 1 ))
        _browser_store "$key" < <(_browser_scan "$dir" "$hidden")
    fi

    BROWSER_SUBS=(); BROWSER_VIDS=()
    [[ -n "${BROWSER_CACHE_SUBS[$key]}" ]] && mapfile -t BROWSER_SUBS <<< "${BROWSER_CACHE_SUBS[$key]}"
    [[ -n "${BROWSER_CACHE_VIDS[$key]}" ]] && mapfile -t BROWSER_VIDS <<< "${BROWSER_CACHE_VIDS[$key]}"
    return 0
}

################################################################################
# INTERACTIVE BROWSER
################################################################################

# Read one keypress into the variable named $1. With $2, give up after that many
# seconds and return 2. Arrow keys and friends come
# back as UP DOWN LEFT RIGHT PGUP PGDN ENTER ESC; anything else as the char.
_browser_read_key() {
    local _key _seq="" _extra _waited=0
    if [[ -n "${2:-}" ]]; then
        # Not "read -t SECONDS": a key that arrives just as that gives up is lost.
        # With -t 0, read only tells whether there is something to read.
        until IFS= read -rs -t 0 2>/dev/null; do
            (( _waited )) && return 2
            sleep "$2"; _waited=1
        done
    fi
    IFS= read -rsn1 _key || return 1

    case "$_key" in
        $'\033')
            IFS= read -rsn2 -t 0.05 _seq || true
            case "$_seq" in
                '[A') _key=UP ;;
                '[B') _key=DOWN ;;
                '[C') _key=RIGHT ;;
                '[D') _key=LEFT ;;
                'OA') _key=UP ;;
                'OB') _key=DOWN ;;
                'OC') _key=RIGHT ;;
                'OD') _key=LEFT ;;
                'OH'|'[H') _key=HOME ;;
                'OF'|'[F') _key=END ;;
                '[5'|'[6')
                    IFS= read -rsn1 -t 0.05 _extra || true
                    [[ "$_seq" == '[5' ]] && _key=PGUP || _key=PGDN
                    ;;
                '[1'|'[4')
                    IFS= read -rsn1 -t 0.05 _extra || true
                    [[ "$_seq" == '[1' ]] && _key=HOME || _key=END
                    ;;
                '[2'|'[3')
                    IFS= read -rsn1 -t 0.05 _extra || true
                    _key=OTHER
                    ;;
                '') _key=ESC ;;
                *) _key=OTHER ;;
            esac
            ;;
        '') _key=ENTER ;;
        $'\177'|$'\b') _key=LEFT ;;
    esac

    printf -v "$1" '%s' "$_key"
}

# Move the browser to directory $1. Relies on the caller's (dynamically
# scoped) locals: current_dir, prev_dir, sel, top, reload.
_browser_goto() {
    local target
    target="$(cd "$1" 2>/dev/null && pwd)" || return 1
    [[ "$target" == //* && "$target" != ///* ]] && target="/${target#//}"
    [[ "$target" == "$current_dir" ]] && return 0
    prev_dir="$current_dir"
    current_dir="$target"
    sel=0
    top=0
    reload=1
}

# Pick from recent directories; echoes the chosen path (nothing if cancelled).
_browser_pick_recent() {
    local -a recent=()
    mapfile -t recent < <(browser_recent_list)

    local i key at=0 count=${#recent[@]}
    (( count > 9 )) && count=9
    while true; do
        {
            printf '\033[H\033[J'
            echo -e "${COLOR_BOLD}${COLOR_YELLOW}RECENT DIRECTORIES${COLOR_RESET}"
            echo ""
            (( count == 0 )) && echo "  (none yet)"
            for (( i = 0; i < count; i++ )); do
                if (( i == at )); then
                    printf '%s %s[%d] %s %s\n' "${UI_PROMPT:->}" "${UI_CHIP:-}" $(( i + 1 )) "${recent[$i]}" "$COLOR_RESET"
                else
                    printf '  %s[%d]%s %s\n' "$COLOR_BRIGHT_GREEN" $(( i + 1 )) "$COLOR_RESET" "${recent[$i]}"
                fi
            done
            echo ""
            echo "  Arrows and Enter, or a number, to jump there; any other key to go back"
        } >&2
        _browser_read_key key || return 0
        (( count > 0 )) || return 0
        case "$key" in
            UP)   at=$(( (at + count - 1) % count )) ;;
            DOWN) at=$(( (at + 1) % count )) ;;
            HOME) at=0 ;;
            END)  at=$(( count - 1 )) ;;
            ENTER|RIGHT) echo "${recent[$at]}"; return 0 ;;
            [1-9]) (( key <= count )) && echo "${recent[$(( key - 1 ))]}"; return 0 ;;
            *) return 0 ;;
        esac
    done
}

# Pad $1 with spaces to $2 characters (printf widths count bytes, not
# characters). Result goes into the variable named $3, not stdout, so the
# redraw loop forks nothing.
_browser_pad() {
    local _text="$1" _n=$(( $2 - ${#1} ))
    (( _n > 0 )) && printf -v _text '%s%*s' "$_text" "$_n" ""
    printf -v "$3" '%s' "$_text"
}

# Truncate $1 to $2 characters, ending in "…" when cut. Result goes into the
# variable named $3.
_browser_fit() {
    local _text="$1" _width="$2"
    if (( ${#_text} > _width )); then
        if (( _width < 1 )); then _text=""; else _text="${_text:0:_width-1}…"; fi
    fi
    printf -v "$3" '%s' "$_text"
}

# Fill rtext/rkind (caller's locals) with the preview pane for directory $1:
# a "Folders" section then a "Videos" section. kinds: h heading, d folder,
# v video, m muted note, b blank.
_browser_build_preview() {
    local dir="$1" show_hidden="$2" name
    local -a subs vids
    rtext=(); rkind=()
    browser_dir_entries "$dir" "$show_hidden" 1
    subs=("${BROWSER_SUBS[@]}")
    vids=("${BROWSER_VIDS[@]}")

    if (( ${#subs[@]} == 0 && ${#vids[@]} == 0 )); then
        rkind+=(m); rtext+=("(no folders or videos)")
        return
    fi
    if (( ${#subs[@]} > 0 )); then
        rkind+=(h); rtext+=("Folders (${#subs[@]})")
        for name in "${subs[@]}"; do rkind+=(d); rtext+=("$name/"); done
    fi
    if (( ${#vids[@]} > 0 )); then
        (( ${#subs[@]} > 0 )) && { rkind+=(b); rtext+=(""); }
        rkind+=(h); rtext+=("Videos (${#vids[@]})")
        for name in "${vids[@]}"; do rkind+=(v); rtext+=("$name"); done
    fi
}

_browser_interactive() {
    local current_dir="$1" prev_dir="" show_hidden=0
    local -a dirs=()
    local sel=0 top=0 reload=1 key msg="" n_videos=0 rows cols visible count i
    local preview_path="" rtext=() rkind=() resized=1 first_screen=1
    local preview_name="" preview_due=0 waited=0 pp="" COLUMNS
    local -a rpic=()
    local pic_w=0 pictures=0
    ui_pictures_on && pictures=1
    trap 'resized=1' WINCH

    printf '\033[2J'

    while true; do
        if (( reload )); then
            browser_dir_entries "$current_dir" "$show_hidden"
            dirs=("${BROWSER_SUBS[@]}")
            n_videos=${#BROWSER_VIDS[@]}
            reload=0
            preview_path=""
            # Nothing to browse here on the first screen: say how to get somewhere
            if (( first_screen && ${#dirs[@]} == 0 && n_videos == 0 )); then
                msg="Nothing here yet. Press T to type a path, or ← to go up."
            fi
            first_screen=0
        fi

        count=${#dirs[@]}
        (( sel >= count )) && sel=$(( count > 0 ? count - 1 : 0 ))

        if (( resized )); then
            rows="$(tput lines 2>/dev/null || echo 24)"
            cols="$(tput cols 2>/dev/null || echo 80)"
            COLUMNS=$cols       # saves the box functions a tput for every line
            resized=0
            printf '\033[2J'
        fi
        visible=$(( rows - 12 ))
        (( visible < 3 )) && visible=3
        (( sel < top )) && top=$sel
        (( sel >= top + visible )) && top=$(( sel - visible + 1 ))

        # Pane widths: two columns when there is room, otherwise just the list
        local two_col=0 lw rw
        if (( cols >= 70 )); then
            two_col=1
            lw=$(( (cols - 3) * 2 / 5 ))
            rw=$(( cols - 3 - lw - 1 ))
        else
            lw=$(( cols - 2 ))
            rw=0
        fi

        # The preview pane follows the highlighted folder, but reading it can be slow
        # (network drives). Move the highlight first, keep the old preview up, and
        # read the new one once the keys pause.
        preview_due=0
        if (( two_col )); then
            pp="$current_dir"
            (( count > 0 )) && pp="$current_dir/${dirs[$sel]}"
            if [[ "$pp" != "$preview_path" ]]; then
                preview_due=1
                # just entered a folder: the old preview belongs somewhere else
                [[ -z "$preview_path" ]] && { rtext=(); rkind=(); rpic=(); preview_name=""; }
            fi
        fi

        # Keys already queued (held arrow, fast typing): handle them first and
        # paint once at the end instead of once per key.
        if (( ! reload )) && IFS= read -rs -t 0 -n 0 2>/dev/null; then
            :
        else
        # ── Draw (repaint in place; no clear, so no flicker) ────────────────
        # Frame width follows the terminal so the box lines up with the panes
        local UI_MAX_WIDTH=$(( cols > 140 ? 140 : cols ))
        local hid_plain hid_styled loc here_plain
        if (( show_hidden )); then
            hid_plain="${UI_DOT_ON} hidden shown"; hid_styled="${UI_WARN}${hid_plain}${COLOR_RESET}"
        else
            hid_plain="${UI_DOT_OFF} hidden off"; hid_styled="${UI_DIM}${hid_plain}${COLOR_RESET}"
        fi
        here_plain="${count} folder(s) ${UI_SEP} ${n_videos} video(s)"
        _ui_short_path "$current_dir" $(( UI_MAX_WIDTH - 6 - ${#hid_plain} )) loc

        printf '\033[?2026h\033[H'      # terminals that can, show the whole paint at once
        ui_box_top "SELECT DIRECTORY"
        ui_box_row "$loc" "${COLOR_WHITE}${loc}${COLOR_RESET}" "$hid_plain" "$hid_styled"
        ui_box_row "$here_plain" "${UI_DIM}${here_plain}${COLOR_RESET}" "" ""
        ui_box_bottom

        local head_l head_r
        local head_txt="FOLDERS"
        (( top > 0 )) && head_txt="FOLDERS  ↑ ${top} above"
        _browser_fit "$head_txt" "$lw" head_l
        if (( two_col )); then
            _browser_fit "PREVIEW${preview_name:+  $preview_name/}" "$rw" head_r
            _browser_pad "$head_l" "$lw" head_l
            printf '%s%s%s %s│%s %s%s%s\033[K\n' "$UI_TITLE" "$head_l" "$COLOR_RESET" "$UI_DIM" "$COLOR_RESET" "$UI_TITLE" "$head_r" "$COLOR_RESET"
        else
            printf '%s%s%s\033[K\n' "$UI_TITLE" "$head_l" "$COLOR_RESET"
        fi

        # Grid rows: visible items, then a down-indicator row
        local grid=$(( visible + 1 )) r idx ltxt lcell rcell rk rt
        local rn=${#rtext[@]} hl="${UI_CHIP:-$_BROWSER_REV}"
        for (( r = 0; r < grid; r++ )); do
            # left cell
            ltxt=""; lcell=""
            idx=$(( top + r ))
            if (( r == grid - 1 )); then
                (( top + visible < count )) && ltxt="  ↓ $(( count - top - visible )) more"
                _browser_pad "$ltxt" "$lw" ltxt
                lcell="${UI_DIM}${ltxt}${COLOR_RESET}"
            elif (( count == 0 )); then
                (( r == 0 )) && ltxt="  (no subdirectories)"
                _browser_pad "$ltxt" "$lw" ltxt
                lcell="${UI_DIM}${ltxt}${COLOR_RESET}"
            elif (( idx < count )); then
                if (( idx == sel )); then
                    if [[ "${UI_ROUNDED:-false}" == true ]]; then
                        # room for the round ends; the bar shows the place without a mark
                        _browser_fit "  ${dirs[$idx]}/" $(( lw - 1 )) ltxt
                    else
                        _browser_fit "${UI_PROMPT} ${dirs[$idx]}/" "$lw" ltxt
                    fi
                    _browser_pad "$ltxt" "$lw" ltxt
                    if declare -F _ui_pill >/dev/null; then _ui_pill "$ltxt" "$hl" lcell
                    else lcell="${hl}${ltxt}${COLOR_RESET}"; fi
                else
                    _browser_fit "  ${dirs[$idx]}/" "$lw" ltxt
                    _browser_pad "$ltxt" "$lw" ltxt
                    lcell="${COLOR_WHITE}${ltxt}${COLOR_RESET}"
                fi
            else
                _browser_pad "" "$lw" lcell
            fi

            # right cell
            rcell=""
            if (( two_col )); then
                rk=""; rt=""
                if (( rn > grid && r == grid - 1 )); then
                    rk=m; rt="… $(( rn - grid + 1 )) more"
                elif (( r < rn )); then
                    rk="${rkind[$r]}"; rt="${rtext[$r]}"
                fi
                _browser_fit "$rt" $(( ${#rpic[@]} > 0 ? rw - pic_w - 2 : rw )) rt
                case "$rk" in
                    h) rcell="${UI_TITLE}${rt}${COLOR_RESET}" ;;
                    d) rcell="${UI_ACCENT}${rt}${COLOR_RESET}" ;;
                    v) rcell="${UI_OK}${rt}${COLOR_RESET}" ;;
                    m) rcell="${UI_DIM}${rt}${COLOR_RESET}" ;;
                    *) rcell="$rt" ;;
                esac
                # the cover sits at the right edge of the preview
                [[ -n "${rpic[$r]:-}" ]] && rcell+=$'\033[K\033['"$(( cols - pic_w ))G${rpic[$r]}${COLOR_RESET}"
                if [[ -n "${rpic[$r]:-}" ]]; then printf '%s %s│%s %s\n' "$lcell" "$UI_DIM" "$COLOR_RESET" "$rcell"
                else printf '%s %s│%s %s\033[K\n' "$lcell" "$UI_DIM" "$COLOR_RESET" "$rcell"; fi
            else
                printf '%s\033[K\n' "$lcell"
            fi
        done

        ui_hint_line "↑↓" "move" "→" "open" "←" "up" "Home/End" "first/last" "PgUp/PgDn" "page"
        ui_hint_line "Enter" "choose highlighted" "S" "choose this location" "Q" "cancel"
        ui_hint_line "~" "home" "-" "previous" "R" "recent" "T" "type path" "." "hidden" "F" "refresh"
        printf '%s%s%s\033[K' "${UI_WARN}" "${msg}" "${COLOR_RESET}"
        printf '\033[J\033[?2026l'
        fi

        # ── Input ───────────────────────────────────────────────────────────
        if (( preview_due )); then
            i=2
            if [[ -z "${BROWSER_CACHE_MTIME["$pp|$show_hidden"]-}" ]]; then
                if [[ "$_BROWSER_BG_KEY" != "$pp|$show_hidden" ]]; then
                    _browser_read_key key 0.04; i=$?
                    (( i == 2 )) && _browser_bg_start "$pp" "$show_hidden"
                fi
                waited=0
                while (( i == 2 )) && ! _browser_bg_ready; do
                    _browser_read_key key 0.05; i=$?
                    # slow: say so instead of showing another folder's contents
                    if (( i == 2 && ++waited == 8 )) && [[ "${rtext[*]-}" != "Reading..." ]]; then
                        rkind=(m); rtext=("Reading..."); rpic=(); preview_name=""
                        (( count > 0 )) && preview_name="${dirs[$sel]}"
                        continue 2
                    fi
                done
                (( i == 2 )) && _browser_bg_collect
            fi
            if (( i == 2 )); then
                _browser_build_preview "$pp" "$show_hidden"
                rpic=()
                if (( pictures && rw >= 44 )); then
                    local cover="" pic_h=$(( visible > 22 ? 22 : visible ))
                    cover="$(find "$pp" -maxdepth 1 -type f -iname "${COVER_FILENAMES%%,*}" -print 2>/dev/null | head -n 1)"
                    pic_w=$(( pic_h * 3 / 2 ))
                    (( pic_w > rw / 2 )) && pic_w=$(( rw / 2 ))
                    [[ -n "$cover" ]] && ! is_online_only "$cover" && ui_picture "$cover" "$pic_w" "$pic_h" && rpic=("${UI_PIC[@]}")
                fi
                preview_path="$pp"; preview_name=""
                (( count > 0 )) && preview_name="${dirs[$sel]}"
                continue
            fi
            (( i == 0 )) || return 1
        else
            _browser_read_key key || return 1
        fi
        msg=""

        case "$key" in
            UP|k)   (( sel > 0 )) && sel=$(( sel - 1 )) ;;
            DOWN|j) (( sel < count - 1 )) && sel=$(( sel + 1 )) ;;
            HOME)   sel=0 ;;
            END)    sel=$(( count > 0 ? count - 1 : 0 )) ;;
            PGUP)   sel=$(( sel - visible )); (( sel < 0 )) && sel=0 ;;
            PGDN)   sel=$(( sel + visible )); (( sel > count - 1 )) && sel=$(( count > 0 ? count - 1 : 0 )) ;;
            RIGHT|l)
                if (( count > 0 )); then
                    # already being read for the preview: use that
                    [[ "$_BROWSER_BG_KEY" == "$current_dir/${dirs[$sel]}|$show_hidden" ]] && _browser_bg_collect
                    _browser_goto "$current_dir/${dirs[$sel]}" || msg="Cannot open ${dirs[$sel]}/"
                fi
                ;;
            ENTER)
                # Choose the highlighted folder; with none, choose this one
                if (( count > 0 )); then
                    TARGET_FOLDER="$current_dir/${dirs[$sel]}"
                else
                    TARGET_FOLDER="$current_dir"
                fi
                browser_recent_add "$TARGET_FOLDER"
                return 0
                ;;
            LEFT|h)
                local parent
                parent="$(dirname "$current_dir")"
                if [[ "$parent" != "$current_dir" ]]; then
                    local came_from="${current_dir##*/}"
                    _browser_goto "$parent"
                    # Re-highlight the folder we just left
                    browser_dir_entries "$current_dir" "$show_hidden"
                    dirs=("${BROWSER_SUBS[@]}")
                    for (( i = 0; i < ${#dirs[@]}; i++ )); do
                        [[ "${dirs[$i]}" == "$came_from" ]] && { sel=$i; break; }
                    done
                fi
                ;;
            s|S|' ')
                TARGET_FOLDER="$current_dir"
                browser_recent_add "$current_dir"
                return 0
                ;;
            q|Q|c|C|ESC)
                return 1
                ;;
            f|F)
                _browser_bg_stop
                browser_cache_clear
                reload=1; preview_path=""
                msg="Refreshed"
                ;;
            '.')
                show_hidden=$(( 1 - show_hidden ))
                sel=0; top=0; reload=1
                ;;
            '~')
                _browser_goto "$HOME" || msg="Home directory not available"
                ;;
            '-')
                if [[ -n "$prev_dir" ]]; then
                    _browser_goto "$prev_dir" || msg="Previous directory is gone"
                else
                    msg="No previous directory yet"
                fi
                ;;
            r|R)
                local picked
                picked="$(_browser_pick_recent)"
                [[ -n "$picked" ]] && { _browser_goto "$picked" || msg="Directory not found: $picked"; }
                printf '\033[2J'
                ;;
            t|T|/)
                local typed validated
                printf '\n\033[?25h'
                # line editing shows what is typed only while the tty echoes
                [[ -n "${saved_tty:-}" ]] && stty "$saved_tty" 2>/dev/null
                IFS= read -e -r -p "${COLOR_CYAN}${SYMBOL_ARROW}${COLOR_RESET} Path: " -i "$current_dir/" typed
                [[ -n "${saved_tty:-}" ]] && stty -icanon -echo min 1 time 0 2>/dev/null
                printf '\033[?25l'
                # a whole path pasted after the folder that was filled in
                case "${typed#"$current_dir"/}" in
                    /*|'~'*|[A-Za-z]:[\\/]*) [[ -d "$typed" ]] || typed="${typed#"$current_dir"/}" ;;
                esac
                typed="${typed/#\~/$HOME}"
                if [[ -n "$typed" ]]; then
                    if validated="$(validate_directory "$typed" 2>/dev/null)" && _browser_goto "$validated"; then
                        :
                    else
                        msg="Directory not found: $typed"
                    fi
                fi
                printf '\033[2J'
                ;;
        esac
    done
}

# Plain prompt for non-interactive terminals (pipes, CI, dumb terminals).
_browser_simple() {
    local current_dir="$1" typed validated
    echo -n "Directory [${current_dir}]: "
    IFS= read -r typed || return 1
    if [[ -z "$typed" ]]; then
        validated="$current_dir"
    else
        typed="${typed/#\~/$HOME}"
        validated="$(validate_directory "$typed" 2>/dev/null)" || {
            echo "Directory not found."
            return 1
        }
    fi
    TARGET_FOLDER="$validated"
    browser_recent_add "$validated"
    return 0
}

# Where the Windows user profiles live when running under WSL (overridable for tests).
BROWSER_WIN_USERS_DIR="${BROWSER_WIN_USERS_DIR:-/mnt/c/Users}"

# Best folder to open the browser in when nothing was asked for: the most recent
# directory, then a Videos / Movies folder, then (under WSL) a Windows user's
# Videos folder, then home.
browser_default_start() {
    local d c
    d="$(browser_recent_list | head -n1)"
    if [[ -n "$d" && -d "$d" ]]; then echo "$d"; return; fi

    for c in "$HOME/Videos" "$HOME/Movies"; do
        if [[ -d "$c" ]]; then echo "$c"; return; fi
    done

    if [[ -d "$BROWSER_WIN_USERS_DIR" ]]; then
        for c in "$BROWSER_WIN_USERS_DIR/${USER:-}/Videos" "$BROWSER_WIN_USERS_DIR"/*/Videos; do
            case "$c" in */Public/*|*/Default*/*|*"/All Users/"*) continue ;; esac
            if [[ -d "$c" ]]; then echo "$c"; return; fi
        done
    fi

    echo "$HOME"
}

# Interactive directory browser. Sets TARGET_FOLDER and returns 0 on select,
# returns 1 on cancel. Optional $1 = starting directory.
browse_directory() {
    local start="${1:-${TARGET_FOLDER:-}}"
    [[ -z "$start" ]] && start="$(browser_default_start)"

    local current_dir
    current_dir="$(cd "$start" 2>/dev/null && pwd)" || current_dir="$HOME"
    [[ "$current_dir" == //* && "$current_dir" != ///* ]] && current_dir="/${current_dir#//}"

    if [[ ! -t 0 || ! -t 1 ]]; then
        _browser_simple "$current_dir"
        return $?
    fi

    # Keep the tty non-canonical for the whole session. `read -n` only does that
    # while it runs, so a key arriving mid-redraw would otherwise be handled by
    # the line discipline (a backspace is swallowed as "erase").
    local saved_tty
    saved_tty="$(stty -g 2>/dev/null)" || saved_tty=""
    [[ -n "$saved_tty" ]] && stty -icanon -echo min 1 time 0 2>/dev/null

    printf '\033[?25l'
    _browser_interactive "$current_dir"
    local rc=$?
    _browser_bg_stop
    [[ -n "$saved_tty" ]] && stty "$saved_tty" 2>/dev/null
    trap - WINCH
    printf '\033[?25h\033[2J\033[H'
    return $rc
}
