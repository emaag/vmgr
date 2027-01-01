#!/bin/bash

################################################################################
#
# VIDEO MANAGER ULTIMATE - MOVIE LIBRARY MODULE
#
# Uses the ThePornDB match that finds covers for the rest of a movie folder:
#
#   movie_details  save title, year, studio, cast ... as movie.nfo (Jellyfin, Kodi)
#   movie_rename   rename folders (and the files named after them) to "Title (Year)"
#   movie_new      everything for a new download: folder, name, details, covers,
#                  and subtitles on request
#
# A movie folder is a folder that holds a video and has no subfolder that holds one.
# Nothing is overwritten. Renames and moves are recorded for undo.
#
# Settings (see core.sh): MOVIE_NAME_PATTERN ({title}, {year}, {studio})
#
# Dependencies: core.sh, logging.sh, utils.sh, covers.sh
# Module: movies.sh
#
################################################################################

# Fill MOVIE_DIRS (sorted) with the movie folders at or under $1
_movie_find_dirs() {
    local root="$1" file dir up
    local -A with=() parent=()
    MOVIE_DIRS=()
    while IFS= read -r -d '' file; do
        dir="${file%/*}"
        [[ -n "${with[$dir]:-}" ]] && continue
        is_video_file "$file" || continue
        with["$dir"]=1
        up="$dir"
        while [[ "$up" != "$root" && "$up" == */* ]]; do
            up="${up%/*}"
            [[ -n "${parent[$up]:-}" ]] && break
            parent["$up"]=1
        done
    done < <(find "$root" -type f ! -path '*/.vmgr-trash/*' -print0 2>/dev/null)
    while IFS= read -r -d '' dir; do
        [[ -z "${parent[$dir]:-}" ]] && MOVIE_DIRS+=("$dir")
    done < <((( ${#with[@]} > 0 )) && printf '%s\0' "${!with[@]}" | sort -z)
}

# Can ThePornDB be asked? Says what is missing.
_movie_ready() {
    if ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
        log_error "This needs curl and jq. Install them first"; return 1
    fi
    if [[ -z "$(_cover_token)" ]]; then
        log_error "This needs a ThePornDB API token in $(_cover_token_file)"; return 1
    fi
}

# Path of $1 below MOVIE_ROOT, for messages
_movie_rel() {
    local rel="${1#"$MOVIE_ROOT"/}"
    [[ "$1" == "$MOVIE_ROOT" ]] && rel="${1##*/}"
    printf '%s' "$rel"
}

# Find the movie of a folder and count the outcome. Prints a line when there is none.
# Returns 0 (TPDB_HIT set), 1 (go on with the next) or 4 (stop).
_movie_match() {
    local dir="$1" rel="$2" rc
    _tpdb_lookup_dir "$dir" "$rel"; rc=$?
    case $rc in
        0) return 0 ;;
        1) ((STATS[movies_nomatch]++)); echo -e "  ${COLOR_YELLOW}no match found:${COLOR_RESET} $rel" ;;
        2) ((STATS[movies_unclear]++)); echo -e "  ${COLOR_YELLOW}${TPDB_COUNT} titles match, skipped${COLOR_RESET} (add the year, like \"(2019)\", to the folder name, or use --choose): $rel" ;;
        3) ((STATS[errors]++)) ;;
        4) return 4 ;;
    esac
    return 1
}

# ── Details ───────────────────────────────────────────────────────────────────

# Print a movie (JSON) as a Jellyfin/Kodi movie.nfo
_movie_nfo() {
    jq -r '
        def x: tostring | gsub("[\u0000-\u0008\u000b\u000c\u000e-\u001f]"; "") | gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;");
        def tag($n): if . == null or . == "" then empty else "  <\($n)>\(x)</\($n)>" end;
        (if (.date // "") == "1970-01-01" then "" else .date // "" end) as $date |
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>", "<movie>",
        (.title | tag("title")),
        ($date[0:4] | tag("year")),
        ($date | tag("premiered")),
        (if (.duration // 0) > 0 then (.duration / 60 | floor | tag("runtime")) else empty end),
        (.description | tag("plot")),
        (.site.name? | tag("studio")),
        ((.directors // [])[]? | .name | tag("director")),
        ((.tags // [])[]? | .name | tag("genre")),
        ((.performers // [])[]? | (.parent.name? // .name) | select(. != null and . != "")
            | "  <actor>", "    <name>\(x)</name>", "    <type>Actor</type>", "  </actor>"),
        "  <uniqueid type=\"theporndb\" default=\"true\">\(.id | x)</uniqueid>",
        "</movie>"' <<< "$1" | tr -d '\r'
}

# Save movie.nfo for a matched movie. Args: folder, name in messages, movie.
# Returns 0 saved/would save, 1 there is one already, 3 failed.
_movie_save_nfo() {
    local dir="$1" rel="$2" hit="$3" tmp="$1/.vmgr-nfo.$$"
    [[ -e "$dir/movie.nfo" ]] && return 1
    if [[ "$DRY_RUN" == true ]]; then
        echo -e "  ${COLOR_YELLOW}[DRY RUN]${COLOR_RESET} Would save movie.nfo from $(_tpdb_label "$hit"): $rel"
    elif _movie_nfo "$hit" > "$tmp" 2>/dev/null && [[ "$(tail -n 1 "$tmp")" == "</movie>" ]] && mv -n -- "$tmp" "$dir/movie.nfo" && [[ ! -e "$tmp" ]]; then
        echo -e "  ${COLOR_GREEN}saved${COLOR_RESET} movie.nfo from $(_tpdb_label "$hit"): $rel"
    else
        rm -f -- "$tmp" 2>/dev/null
        ((STATS[errors]++))
        echo -e "  ${COLOR_RED}failed${COLOR_RESET} to save movie.nfo: $rel"
        return 3
    fi
    ((STATS[movies_info]++))
    return 0
}

# Save the details of every movie folder under $1
movie_details() {
    local dir rel rc have=0
    MOVIE_ROOT="$(cd "$1" 2>/dev/null && pwd)" || { log_error "Folder not found: $1"; return 1; }
    _movie_ready || return 1
    log_info "Looking up movies in: $MOVIE_ROOT"
    echo ""
    _movie_find_dirs "$MOVIE_ROOT"
    for dir in "${MOVIE_DIRS[@]}"; do
        ((STATS[movies_checked]++))
        if [[ -e "$dir/movie.nfo" ]]; then have=$(( have + 1 )); continue; fi
        rel="$(_movie_rel "$dir")"
        _movie_match "$dir" "$rel"; rc=$?
        (( rc == 4 )) && return 1
        (( rc == 0 )) && _movie_save_nfo "$dir" "$rel" "$TPDB_HIT"
    done
    (( ${#MOVIE_DIRS[@]} == 0 )) && log_info "No folders with a video found"
    (( have > 0 )) && echo -e "  ${COLOR_BOLD}Already have a movie.nfo: $have${COLOR_RESET}"
    echo ""
    return 0
}

# ── Names ─────────────────────────────────────────────────────────────────────

# Folder name for a movie (JSON), from MOVIE_NAME_PATTERN, safe on Windows drives
_movie_name() {
    local title year studio name="${MOVIE_NAME_PATTERN:-{title\} ({year\})}"
    title="$(jq -r '.title // ""' <<< "$1" | tr -d '\r')"
    year="$(jq -r 'if (.date // "") == "1970-01-01" then "" else (.date // "")[0:4] end' <<< "$1" | tr -d '\r')"
    studio="$(jq -r '.site.name? // ""' <<< "$1" | tr -d '\r')"
    [[ -z "$title" ]] && return 1
    [[ -z "$year" ]] && name="${name//(\{year\})/}"
    [[ -z "$studio" ]] && name="${name//\[\{studio\}\]/}"
    # quoted: "&" in a replacement stands for the match on bash 5.2
    name="${name//\{title\}/"$title"}"
    name="${name//\{year\}/"$year"}"
    name="${name//\{studio\}/"$studio"}"
    name="$(printf '%s' "$name" | tr '\n\t' '  ' | sed -E 's/: +/ - /g; s/:/-/g; s#[/\\|]#-#g; s/[?*"<>]//g; s/ +/ /g; s/^[ .]+//; s/[ .]+$//')"
    [[ -n "$name" ]] && printf '%s' "${name:0:180}"
}

# Rename a movie folder to $3, and the files in it that carry the old folder name or the
# name of its only video. Args: folder, name in messages, new name, "true" to do it.
# Leaves the folder's path in MOVIE_DIR. Returns 0 done, 1 nothing to do, 3 could not.
_movie_rename_one() {
    local dir="$1" rel="$2" new="$3" apply="$4" old="${1##*/}" parent="${1%/*}" file base video rest prefix i
    local -a from=() to=() prefixes=()
    MOVIE_DIR="$dir"
    prefixes=("$old")
    video="$(_only_video_in "$dir")"
    if [[ -n "$video" ]]; then base="${video##*/}"; prefixes=("${base%.*}" "$old"); fi
    for file in "$dir"/*; do
        [[ -f "$file" ]] || continue
        base="${file##*/}"
        for prefix in "${prefixes[@]}"; do
            rest="${base#"$prefix"}"
            if [[ "$rest" != "$base" && "$rest" =~ ^[^[:alnum:]] ]]; then
                if [[ "$base" != "$new$rest" ]]; then
                    if [[ -e "$dir/$new$rest" && ! "$dir/$new$rest" -ef "$file" ]]; then
                        echo -e "  ${COLOR_YELLOW}skipped, the name is taken:${COLOR_RESET} $rel/$new$rest"
                        return 3
                    fi
                    from+=("$file"); to+=("$dir/$new$rest")
                fi
                break
            fi
        done
    done
    (( ${#from[@]} == 0 )) && [[ "$old" == "$new" ]] && return 1
    if [[ "$old" != "$new" && -e "$parent/$new" && ! "$parent/$new" -ef "$dir" ]]; then
        echo -e "  ${COLOR_YELLOW}skipped, the name is taken:${COLOR_RESET} $new  (for $rel)"
        return 3
    fi

    local note=""
    (( ${#from[@]} > 0 )) && note=" (and $(plural ${#from[@]} "file name") in it)"
    if [[ "$apply" != true || "$DRY_RUN" == true ]]; then
        ui_change_line "$old" "$new$note" true
        ((STATS[movies_renamed]++))
        return 0
    fi
    for i in "${!from[@]}"; do
        if move_exact "${from[$i]}" "${to[$i]}" 2>/dev/null; then undo_record "${from[$i]}" "${to[$i]}"
        else log_error "Could not rename: ${from[$i]}"; return 3; fi
    done
    if [[ "$old" != "$new" ]]; then
        if move_exact "$dir" "$parent/$new" 2>/dev/null; then undo_record "$dir" "$parent/$new"; MOVIE_DIR="$parent/$new"
        else log_error "Could not rename: $dir"; return 3; fi
    fi
    ui_change_line "$old" "$new$note" false
    ((STATS[movies_renamed]++))
    return 0
}

# A before/after pair, themed when the theme is loaded
ui_change_line() {
    if declare -F ui_change >/dev/null; then ui_change "$1" "$2" "$3"; else echo "  $1 -> $2"; fi
}

# Rename every movie folder under $1. $2 = true to do it, else only show.
movie_rename() {
    local apply="${2:-false}" dir rel rc right=0
    MOVIE_ROOT="$(cd "$1" 2>/dev/null && pwd)" || { log_error "Folder not found: $1"; return 1; }
    _movie_ready || return 1
    log_info "Looking up movies in: $MOVIE_ROOT"
    echo ""
    _movie_find_dirs "$MOVIE_ROOT"
    for dir in "${MOVIE_DIRS[@]}"; do
        ((STATS[movies_checked]++))
        rel="$(_movie_rel "$dir")"
        _movie_match "$dir" "$rel"; rc=$?
        (( rc == 4 )) && return 1
        (( rc == 0 )) || continue
        _movie_rename_one "$dir" "$rel" "$(_movie_name "$TPDB_HIT")" "$apply"; rc=$?
        (( rc == 1 )) && right=$(( right + 1 ))
    done
    (( ${#MOVIE_DIRS[@]} == 0 )) && log_info "No folders with a video found"
    (( right > 0 )) && echo -e "  ${COLOR_BOLD}Already the right name: $right${COLOR_RESET}"
    echo ""
    if [[ "$apply" != true && "$DRY_RUN" != true ]] && (( STATS[movies_renamed] > 0 )); then
        MOVIE_PREVIEWED=${STATS[movies_renamed]}
        [[ "$INTERACTIVE" == true ]] || echo -e "${COLOR_YELLOW}Preview only. Run again with --apply to rename (Undo puts the names back).${COLOR_RESET}"
    fi
    return 0
}

# ── New downloads ─────────────────────────────────────────────────────────────

# Details and covers for a folder. Args: folder (may not exist yet in a dry run),
# name in messages, movie (JSON, empty when there was no match)
_movie_fill() {
    local dir="$1" rel="$2" hit="$3" target="${COVER_FILENAMES%%,*}" rc=1
    target="${target// /}"
    COVER_ROOT="$MOVIE_ROOT"
    [[ -n "$hit" ]] && _movie_save_nfo "$dir" "$rel" "$hit"
    if [[ ! -e "$dir/$target" ]]; then
        [[ -n "$hit" ]] && { _cover_save_hit "$dir" "$rel" "$hit"; rc=$?; }
        if (( rc == 1 )) && [[ -d "$dir" ]] && command -v ffmpeg >/dev/null 2>&1 && command -v ffprobe >/dev/null 2>&1; then
            _cover_make_one "$dir"; rc=$?
        fi
        (( rc == 0 )) && ((STATS[covers_made]++))
    fi
    if [[ "${MOVIE_SUBTITLES:-false}" == true && -d "$dir" ]]; then
        generate_subtitles_in_directory "$dir" "$WHISPER_MODEL" "$SUBTITLE_FORMAT" "$SUBTITLE_LANGUAGE" "$DRY_RUN"
    fi
}

# Give a loose video its own folder, with the files that share its name.
# Args: video, folder name. Leaves the folder in MOVIE_DIR. Returns 0, or 3 on failure.
_movie_make_folder() {
    local video="$1" new="$2" parent="${1%/*}" stem="${1##*/}" file rest
    stem="${stem%.*}"
    MOVIE_DIR="$parent/$new"
    if [[ -e "$MOVIE_DIR" ]]; then
        echo -e "  ${COLOR_YELLOW}skipped, the folder exists already:${COLOR_RESET} $new"
        return 3
    fi
    ((STATS[movies_renamed]++))
    ui_change_line "${video##*/}" "$new/$new.${video##*.}" "$DRY_RUN"
    [[ "$DRY_RUN" == true ]] && return 0
    mkdir -- "$MOVIE_DIR" 2>/dev/null || { log_error "Could not create: $MOVIE_DIR"; return 3; }
    for file in "$parent/$stem".*; do
        [[ -f "$file" ]] || continue
        rest="${file##*/}"; rest="${rest#"$stem"}"
        if mv -n -- "$file" "$MOVIE_DIR/$new$rest" 2>/dev/null && [[ ! -e "$file" ]]; then undo_record "$file" "$MOVIE_DIR/$new$rest"
        else log_error "Could not move: $file"; rmdir -- "$MOVIE_DIR" 2>/dev/null; return 3; fi
    done
}

# One loose video. $2 = true when it was named by the user: then it gets a folder even
# without a match. Returns 4 to stop.
_movie_new_file() {
    local video="$1" named="$2" rel stem rc hit="" new
    rel="$(_movie_rel "$video")"; stem="${video##*/}"; stem="${stem%.*}"
    ((STATS[movies_checked]++))
    _tpdb_lookup "$stem" "$rel"; rc=$?
    (( rc == 4 )) && return 4
    if (( rc == 0 )); then
        hit="$TPDB_HIT"; new="$(_movie_name "$hit")"
    else
        (( rc == 1 )) && ((STATS[movies_nomatch]++)); (( rc == 2 )) && ((STATS[movies_unclear]++)); (( rc == 3 )) && ((STATS[errors]++))
        echo -e "  ${COLOR_YELLOW}$( (( rc == 2 )) && echo "$TPDB_COUNT titles match" || echo "no match found"):${COLOR_RESET} $rel"
        [[ "$named" == true ]] || return 0
        new="$(_cover_query "$stem")"; [[ -z "$new" ]] && new="$stem"
    fi
    _movie_make_folder "$video" "$new" || return 0
    _movie_fill "$MOVIE_DIR" "$new" "$hit"
    return 0
}

# One movie folder. Returns 4 to stop.
_movie_new_dir() {
    local dir="$1" rel rc hit=""
    rel="$(_movie_rel "$dir")"
    ((STATS[movies_checked]++))
    _movie_match "$dir" "$rel"; rc=$?
    (( rc == 4 )) && return 4
    MOVIE_DIR="$dir"
    if (( rc == 0 )); then
        hit="$TPDB_HIT"
        _movie_rename_one "$dir" "$rel" "$(_movie_name "$hit")" true
        rel="$(_movie_rel "$MOVIE_DIR")"
    fi
    _movie_fill "$MOVIE_DIR" "$rel" "$hit"
    return 0
}

# Get new downloads ready. $1 is a video, a movie folder, or a folder of them: then
# every movie folder in it is done, and each loose video ThePornDB knows gets a folder.
movie_new() {
    local path="$1" dir file video rc
    _movie_ready || return 1
    if [[ -f "$path" ]]; then
        is_video_file "$path" || { log_error "Not a video: $path"; return 1; }
        MOVIE_ROOT="$(cd "$(dirname "$path")" && pwd)"
        echo ""
        _movie_new_file "$MOVIE_ROOT/${path##*/}" true || return 1
        echo ""
        return 0
    fi
    MOVIE_ROOT="$(cd "$path" 2>/dev/null && pwd)" || { log_error "Not found: $path"; return 1; }
    log_info "Getting movies ready in: $MOVIE_ROOT"
    echo ""
    _movie_find_dirs "$MOVIE_ROOT"
    local -a loose=()
    for file in "$MOVIE_ROOT"/*; do
        [[ -f "$file" ]] && is_video_file "$file" && loose+=("$file")
    done
    # several loose videos: a folder of downloads, unless its name is a movie (cd1, cd2)
    if (( ${#MOVIE_DIRS[@]} == 1 && ${#loose[@]} > 1 )) && [[ "${MOVIE_DIRS[0]}" == "$MOVIE_ROOT" ]]; then
        local ask="$TPDB_CHOOSE"
        TPDB_CHOOSE=false; _tpdb_lookup_dir "$MOVIE_ROOT" "$(_movie_rel "$MOVIE_ROOT")"; rc=$?; TPDB_CHOOSE="$ask"
        (( rc == 4 )) && return 1
        if (( rc == 0 )); then loose=(); else MOVIE_DIRS=(); fi
    elif [[ "${MOVIE_DIRS[0]:-}" == "$MOVIE_ROOT" ]]; then
        loose=()
    fi
    for dir in "${MOVIE_DIRS[@]}"; do _movie_new_dir "$dir"; (( $? == 4 )) && return 1; done
    for video in "${loose[@]}"; do _movie_new_file "$video" false; (( $? == 4 )) && return 1; done
    (( ${#MOVIE_DIRS[@]} + ${#loose[@]} == 0 )) && log_info "No videos found"
    echo ""
    return 0
}

# ── Library health ────────────────────────────────────────────────────────────

# Look at one video. Prints "WIDTH HEIGHT STATE SECONDS"; STATE is ok, unreadable or short
# (nothing can be decoded near its end, as in an unfinished download).
_health_probe() {
    local file="$1" out w h dur
    out="$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height:format=duration -of default=nw=1 "$file" 2>/dev/null </dev/null | tr -d '\r')"
    w="$(sed -n 's/^width=//p' <<< "$out" | head -n 1)"; h="$(sed -n 's/^height=//p' <<< "$out" | head -n 1)"
    dur="$(sed -n 's/^duration=//p' <<< "$out" | head -n 1)"; dur="${dur%.*}"
    if [[ ! "$w" =~ ^[0-9]+$ || ! "$h" =~ ^[0-9]+$ ]]; then echo "0 0 unreadable"; return; fi
    if [[ "$dur" =~ ^[0-9]+$ ]] && (( dur > 30 )) &&
       ! ffmpeg -v error -ss "$(( dur - 15 ))" -i "$file" -map 0:v:0 -frames:v 1 -f framecrc - 2>/dev/null </dev/null | grep -q '^[^#]'; then
        echo "$w $h short $dur"; return
    fi
    echo "$w $h ok $dur"
}

# Is the video $1 an unfinished download? Download programs reserve the whole file first,
# so parts that are still to come are blank. Looks at 32 places from start to end; in a
# finished video none of them is all zeros.
_health_blank() {
    local size i
    size="$(get_file_size "$1")"
    [[ "$size" =~ ^[0-9]+$ ]] && (( size >= 65536 )) || return 1
    for (( i = 0; i < 32; i++ )); do
        [[ "$(tail -c "+$(( (size - 65536) / 31 * i + 1 ))" "$1" 2>/dev/null | head -c 65536 | tr -d '\0' | wc -c)" -eq 0 ]] && return 0
    done
    [[ "$(tail -c 65536 "$1" 2>/dev/null | tr -d '\0' | wc -c)" -eq 0 ]]
}

# Print one group of findings: the first 10, the rest are in the report file.
_health_group() {
    local title="$1" color="$2" n; shift 2
    n=$#
    { echo "$title ($n)"; (( n > 0 )) && printf '  %s\n' "$@"; echo ""; } >> "$HEALTH_REPORT"
    (( n == 0 )) && { echo -e "  ${COLOR_GREEN}${SYMBOL_CHECK}${COLOR_RESET} $title: none"; return; }
    STATS[movies_problems]=$(( ${STATS[movies_problems]:-0} + n ))
    echo -e "  ${color}${SYMBOL_WARN}${COLOR_RESET} ${COLOR_BOLD}$title: $n${COLOR_RESET}"
    printf '      %s\n' "${@:1:10}"
    (( n > 10 )) && echo "      ... and $(( n - 10 )) more"
    return 0
}

# Report what needs attention in a library: videos that do not play or are cut short,
# low resolution, likely duplicates, and missing covers, details and subtitles.
library_health() {
    local file dir base size key rel i n=0 total w h state target
    local -a files=() bad=() short=() low=() dup=() nocover=() nonfo=() nosub=() dirs=() found=() part=()
    HEALTH_ITEMS=()
    local -A sizes=() by_size=() first=() unfinished=()
    MOVIE_ROOT="$(cd "$1" 2>/dev/null && pwd)" || { log_error "Folder not found: $1"; return 1; }
    while IFS= read -r -d '' file; do is_video_file "$file" && files+=("$file"); done \
        < <(find "$MOVIE_ROOT" -type f ! -path '*/.vmgr-trash/*' -print0 2>/dev/null | sort -z)
    local -a LOCAL_FILES=("${files[@]}")
    drop_online_only "$MOVIE_ROOT" video
    files=("${LOCAL_FILES[@]}")
    total=${#files[@]}
    if (( total == 0 )); then
        if (( ONLINE_SKIPPED > 0 )); then log_info "There is nothing else to check in: $MOVIE_ROOT"
        else log_info "No videos found in: $MOVIE_ROOT"; fi
        return 0
    fi
    log_info "Checking $(plural "$total" video) in: $MOVIE_ROOT"

    local reports="${LOG_DIR:-$HOME/.video-manager-logs}/health-reports" work
    mkdir -p "$reports" 2>/dev/null || reports="$(mktemp -d)"
    HEALTH_REPORT="$reports/${MOVIE_ROOT##*/}_$(date +%Y%m%d-%H%M%S).txt"
    printf 'Library health: %s\n%s, %s videos\n\n' "$MOVIE_ROOT" "$(date '+%Y-%m-%d %H:%M')" "$total" > "$HEALTH_REPORT"

    if command -v ffprobe >/dev/null 2>&1 && command -v ffmpeg >/dev/null 2>&1; then
        work="$(mktemp -d)" || return 1
        for (( i = 0; i < total; i++ )); do
            _health_probe "${files[$i]}" > "$work/$i" &
            if (( (i + 1) % 4 == 0 || i + 1 == total )); then
                wait
                [[ -t 1 ]] && declare -F ui_progress >/dev/null && ui_progress "$(( i + 1 ))" "$total" "Checking" "${files[$i]##*/}"
            fi
        done
        [[ -t 1 ]] && progress_break
        for (( i = 0; i < total; i++ )); do
            read -r w h state _ < "$work/$i"
            rel="$(_movie_rel "${files[$i]}")"
            if [[ "$state" != ok && -r "${files[$i]}" ]] && _health_blank "${files[$i]}"; then
                part+=("$rel"); found+=("part"$'\x1f'"$rel"$'\x1f'); unfinished["${files[$i]}"]=1
                continue
            fi
            case "$state" in
                unreadable) bad+=("$rel"); found+=("bad"$'\x1f'"$rel"$'\x1f') ;;
                short) short+=("$rel"); found+=("short"$'\x1f'"$rel"$'\x1f') ;;
            esac
            if [[ "$state" != unreadable ]] && (( h < HEALTH_MIN_HEIGHT && w < HEALTH_MIN_HEIGHT * 16 / 9 )); then
                low+=("$rel (${w}x$h)"); found+=("low"$'\x1f'"$rel"$'\x1f'"${w}x$h")
            fi
        done
        rm -rf -- "$work"
    else
        log_warning "ffmpeg is not installed: skipping the checks for broken and low-resolution videos"
    fi

    for file in "${files[@]}"; do
        size="$(get_file_size "$file")"; sizes["$file"]="${size:-0}"
        by_size["${size:-0}"]=$(( ${by_size[${size:-0}]:-0} + 1 ))
        base="${file%.*}"; n=0
        for i in "$base".srt "$base".vtt "$base".ass "$base".ssa "$base".sub "$base".*.srt "$base".*.vtt; do [[ -f "$i" ]] && { n=1; break; }; done
        (( n == 0 )) && nosub+=("$(_movie_rel "$file")")
    done
    for file in "${files[@]}"; do
        size="${sizes[$file]}"
        (( size > 0 && ${by_size[$size]} > 1 )) || continue
        [[ -n "${unfinished[$file]:-}" ]] && continue      # blank files all look the same
        key="$size:$(_dup_quick_hash "$file")"
        if [[ -n "${first[$key]:-}" ]]; then
            rel="$(_movie_rel "$file")"
            dup+=("$rel  =  ${first[$key]}"); found+=("dup"$'\x1f'"$rel"$'\x1f'"${first[$key]}")
        else first["$key"]="$(_movie_rel "$file")"; fi
    done

    target="${COVER_FILENAMES%%,*}"; target="${target// /}"
    _movie_find_dirs "$MOVIE_ROOT"
    for dir in "${MOVIE_DIRS[@]}"; do
        rel="$(_movie_rel "$dir")"
        [[ -n "$(find "$dir" -maxdepth 1 -iname "$target" -print 2>/dev/null)" ]] || nocover+=("$rel")
        [[ -n "$(find "$dir" -maxdepth 1 -iname '*.nfo' -print 2>/dev/null)" ]] || nonfo+=("$rel")
    done

    echo ""
    _health_group "Videos that cannot be read" "$COLOR_RED" "${bad[@]}"
    _health_group "Videos that may be cut short" "$COLOR_RED" "${short[@]}"
    _health_group "Unfinished downloads" "$COLOR_YELLOW" "${part[@]}"
    _health_group "Likely duplicates" "$COLOR_YELLOW" "${dup[@]}"
    _health_group "Low resolution (under ${HEALTH_MIN_HEIGHT}p)" "$COLOR_YELLOW" "${low[@]}"
    _health_group "Folders without a cover" "$COLOR_YELLOW" "${nocover[@]}"
    _health_group "Folders without movie details" "$COLOR_YELLOW" "${nonfo[@]}"
    _health_group "Videos without a subtitle file" "$COLOR_YELLOW" "${nosub[@]}"
    STATS[files_processed]=$total
    echo ""
    log_info "Full list: $HEALTH_REPORT"
    if declare -F _health_save >/dev/null; then
        HEALTH_LAST="${HEALTH_REPORT%/*}/last-results"
        _health_save "${found[@]}"
        [[ "${INTERACTIVE:-false}" != true ]] && (( ${#found[@]} > 0 )) &&
            log_info "To play, replace or trash these videos, open vmgr and press L, then F"
    fi
    return 0
}

# Module loaded successfully
return 0
