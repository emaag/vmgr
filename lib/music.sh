#!/usr/bin/env bash
#
# Video Manager Ultimate - Music Module
#
# Reads audio tags (artist, album, title, track ...) and organizes a music
# library from them:
# - Tag reading through ffprobe (mp3, flac, m4a, ogg, opus ... all the same way)
# - `vmgr music <dir>`: plan a move of every tagged file to
#   <artist>/<album>/<track> - <title>.<ext>; report only until --apply
# - The catalog (catalog.sh) stores the same tags, so music is searchable by
#   artist, album and title, including on drives that are offline
#
# Settings (see core.sh, saved in config profiles):
#   MUSIC_PATTERN   Destination pattern with {albumartist} {artist} {album}
#                   {title} {track} {disc} {year} {genre}; "/" starts a folder
#   MUSIC_DEST      Root folder for the organized library (default: the scanned folder)
#
# Dependencies: core.sh, logging.sh, utils.sh (ffprobe for tags)
# Module: music.sh
#

# Tag fields of the last file read, empty when absent.
MUSIC_ARTIST=""; MUSIC_ALBUMARTIST=""; MUSIC_ALBUM=""; MUSIC_TITLE=""
MUSIC_TRACK=""; MUSIC_DISC=""; MUSIC_YEAR=""; MUSIC_GENRE=""; MUSIC_BITRATE=""

_music_reset_tags() {
    MUSIC_ARTIST=""; MUSIC_ALBUMARTIST=""; MUSIC_ALBUM=""; MUSIC_TITLE=""
    MUSIC_TRACK=""; MUSIC_DISC=""; MUSIC_YEAR=""; MUSIC_GENRE=""; MUSIC_BITRATE=""
}

# Take one "key value" tag from ffprobe into the MUSIC_* fields. Keys differ by
# format (artist, ARTIST, TRACKNUMBER, album_artist ...), so they are matched
# case-insensitively. The first value seen wins. Control characters (a tag with
# a newline or tab in it) are dropped so records and file names stay one line.
_music_take_tag() {
    local key="${1,,}" val="${2//[[:cntrl:]]/}"
    val="${val#"${val%%[![:space:]]*}"}"; val="${val%"${val##*[![:space:]]}"}"
    [[ -n "$val" ]] || return 0
    case "$key" in
        artist)                      [[ -n "$MUSIC_ARTIST" ]] || MUSIC_ARTIST="$val" ;;
        album_artist|albumartist)    [[ -n "$MUSIC_ALBUMARTIST" ]] || MUSIC_ALBUMARTIST="$val" ;;
        album)                       [[ -n "$MUSIC_ALBUM" ]] || MUSIC_ALBUM="$val" ;;
        title)                       [[ -n "$MUSIC_TITLE" ]] || MUSIC_TITLE="$val" ;;
        track|tracknumber)           [[ -n "$MUSIC_TRACK" ]] || { val="${val%%/*}"; [[ "$val" =~ ^[0-9]+$ ]] && MUSIC_TRACK=$(( 10#$val )); } ;;
        disc|discnumber)             [[ -n "$MUSIC_DISC" ]] || { val="${val%%/*}"; [[ "$val" =~ ^[0-9]+$ ]] && MUSIC_DISC=$(( 10#$val )); } ;;
        date|year|originaldate)      [[ -n "$MUSIC_YEAR" ]] || { [[ "$val" =~ ^[0-9]{4} ]] && MUSIC_YEAR="${BASH_REMATCH[0]}"; } ;;
        genre)                       [[ -n "$MUSIC_GENRE" ]] || MUSIC_GENRE="$val" ;;
    esac
    return 0
}

# Read a file's tags into the MUSIC_* fields (and MUSIC_BITRATE, bits/s).
# Returns 1 when ffprobe is missing or cannot read the file.
music_read_tags() {
    local file="$1" k v
    _music_reset_tags
    command -v ffprobe >/dev/null 2>&1 || return 1
    local out
    out="$(ffprobe -v error -show_entries format=bit_rate:format_tags -of default=nw=1 "$file" 2>/dev/null)" || return 1
    while IFS='=' read -r k v; do
        case "$k" in
            bit_rate) [[ "$v" =~ ^[0-9]+$ ]] && MUSIC_BITRATE="$v" ;;
            TAG:*)    _music_take_tag "${k#TAG:}" "$v" ;;
        esac
    done <<< "$out"
    return 0
}

################################################################################
# PATH BUILDING
################################################################################

# Make one tag value safe as a file or folder name: characters that are
# illegal on common filesystems become "-", runs of spaces collapse, leading
# and trailing dots/spaces go. Prints the result ("" when nothing is left).
_music_clean_name() { _music_clean "$1"; printf '%s' "$MUSIC_CLEAN"; }

# Same, but leaves the result in MUSIC_CLEAN: no subshell, which matters when this
# runs a dozen times per file over tens of thousands of files.
MUSIC_CLEAN=""
_music_clean() {
    local s="$1"
    s="${s//[\/\\:*?\"<>|]/-}"
    s="${s//[[:cntrl:]]/}"
    while [[ "$s" == *"  "* ]]; do s="${s//  / }"; done
    s="${s#"${s%%[![:space:].]*}"}"; s="${s%"${s##*[![:space:].]}"}"
    MUSIC_CLEAN="${s:0:100}"
}

# True when a tag looks like text decoded the wrong way (a UTF-16 byte-order mark read
# as Latin-1, "ÿþ...", or the replacement character). Such a value would make a junk
# folder name, so the file is skipped and reported instead. Compared as raw bytes so
# it works in any locale.
_music_suspect() {
    [[ "$1" == $'\xc3\xbf'* || "$1" == $'\xc3\xbe'* || "$1" == *$'\xef\xbf\xbd'* ]]
}

# Expand MUSIC_PATTERN for one file. Uses the MUSIC_* fields plus the album
# artist/disc decisions made by the caller.
# Args: file extension, album artist to use, whether the album spans several discs
# Prints the path relative to the destination root, extension included.
_music_dest_relpath() { _music_dest_relpath_set "$@"; printf '%s' "$MUSIC_RELPATH"; }

# Same, result in MUSIC_RELPATH (no subshell).
MUSIC_RELPATH=""
_music_dest_relpath_set() {
    local ext="$1" aartist="$2" multidisc="$3"
    local artist title track album genre
    _music_clean "${MUSIC_ARTIST:-$aartist}"; artist="$MUSIC_CLEAN"
    _music_clean "$MUSIC_TITLE"; title="$MUSIC_CLEAN"
    _music_clean "$MUSIC_ALBUM"; album="$MUSIC_CLEAN"
    _music_clean "$aartist"; aartist="$MUSIC_CLEAN"
    _music_clean "$MUSIC_GENRE"; genre="$MUSIC_CLEAN"
    [[ -n "$aartist" ]] || aartist="Unknown Artist"
    [[ -n "$artist" ]] || artist="$aartist"
    [[ -n "$album" ]] || album="Unknown Album"
    if [[ -z "$title" ]]; then _music_clean "${MUSIC_FILE_STEM:-Unknown Title}"; title="$MUSIC_CLEAN"; fi

    track=""
    if [[ -n "$MUSIC_TRACK" ]]; then
        printf -v track '%02d' "$MUSIC_TRACK"
        [[ "$multidisc" == true && -n "$MUSIC_DISC" ]] && track="${MUSIC_DISC}-${track}"
    fi

    local seg out="" pat="${MUSIC_PATTERN:-{albumartist\}/{album\}/{track\} - {title\}}"
    local -a parts=()
    IFS='/' read -ra parts <<< "$pat"
    for seg in "${parts[@]}"; do
        seg="${seg//\{albumartist\}/$aartist}"
        seg="${seg//\{artist\}/$artist}"
        seg="${seg//\{album\}/$album}"
        seg="${seg//\{title\}/$title}"
        seg="${seg//\{track\}/$track}"
        seg="${seg//\{disc\}/$MUSIC_DISC}"
        seg="${seg//\{year\}/$MUSIC_YEAR}"
        seg="${seg//\{genre\}/$genre}"
        # a missing track number leaves "- Title": drop the dangling separator
        seg="${seg#"${seg%%[![:space:]-]*}"}"
        seg="${seg%"${seg##*[![:space:]]}"}"
        [[ -n "$seg" ]] || continue
        out+="${out:+/}$seg"
    done
    [[ -n "$out" ]] || out="$title"
    MUSIC_RELPATH="$out.$ext"
}

################################################################################
# ORGANIZE
################################################################################

# Cover images that travel with an album folder.
_MUSIC_SIDECARS=("folder.jpg" "cover.jpg" "front.jpg" "folder.png" "cover.png")

# Decide where every file goes. Works on the caller's arrays: files, t_artist,
# t_aartist, t_album, t_title, t_track, t_disc, t_year, t_genre in; dests and
# status (move, inplace, conflict, untagged) and the counters untagged, inplace,
# conflict, tomove out. With MUSIC_OFFLINE=true nothing is read from disk: a
# target counts as taken when it is a key of the MUSIC_KNOWN array (the catalog).
_music_decide() {
    local dest_root="$1"
    local -A group_artists=() group_count=() group_maxdisc=() taken=()
    local i n=${#files[@]} base stem key
    # One spelling per artist and per album, whatever the capitalization ("A Pox On The
    # Pioneers" / "A Pox on the Pioneers" on different tracks would otherwise become two
    # folders): the spelling most files use wins, the first seen on a tie.
    local -A sp_count=() sp_best=() sp_bestn=()
    local v k c
    for (( i = 0; i < n; i++ )); do
        for v in "${t_artist[$i]}" "${t_aartist[$i]}"; do
            [[ -n "$v" ]] || continue
            k="a|${v,,}"; c=$(( ${sp_count["$k|$v"]:-0} + 1 )); sp_count["$k|$v"]=$c
            (( c > ${sp_bestn[$k]:-0} )) && { sp_bestn[$k]=$c; sp_best[$k]="$v"; }
        done
        v="${t_album[$i]}"
        if [[ -n "$v" ]]; then
            k="b|${v,,}"; c=$(( ${sp_count["$k|$v"]:-0} + 1 )); sp_count["$k|$v"]=$c
            (( c > ${sp_bestn[$k]:-0} )) && { sp_bestn[$k]=$c; sp_best[$k]="$v"; }
        fi
    done
    for (( i = 0; i < n; i++ )); do
        [[ -z "${t_artist[$i]}" ]]  || t_artist[i]="${sp_best["a|${t_artist[$i],,}"]}"
        [[ -z "${t_aartist[$i]}" ]] || t_aartist[i]="${sp_best["a|${t_aartist[$i],,}"]}"
        [[ -z "${t_album[$i]}" ]]   || t_album[i]="${sp_best["b|${t_album[$i],,}"]}"
    done
    for (( i = 0; i < n; i++ )); do
        [[ -n "${t_album[$i]}" ]] || continue
        key="${files[$i]%/*}|${t_album[$i]}"
        # distinct track artists per album folder: more than one means a compilation
        if [[ "${group_artists[$key]:-}" != *"|${t_artist[$i]}|"* ]]; then
            group_artists[$key]+="|${t_artist[$i]}|"
            group_count[$key]=$(( ${group_count[$key]:-0} + 1 ))
        fi
        (( ${t_disc[$i]:-0} > ${group_maxdisc[$key]:-0} )) && group_maxdisc[$key]="${t_disc[$i]}"
    done
    local aartist multidisc relpath dest src ext_lc
    suspect=0
    for (( i = 0; i < n; i++ )); do
        src="${files[$i]}"
        if [[ -z "${t_artist[$i]}${t_aartist[$i]}${t_album[$i]}${t_title[$i]}" ]]; then
            status[i]=untagged; untagged=$(( untagged + 1 )); continue
        fi
        if _music_suspect "${t_artist[$i]}" || _music_suspect "${t_aartist[$i]}" || _music_suspect "${t_album[$i]}" || _music_suspect "${t_title[$i]}"; then
            status[i]=suspect; suspect=$(( suspect + 1 )); continue
        fi
        base="${src##*/}"; stem="${base%.*}"; ext_lc="${base##*.}"; ext_lc="${ext_lc,,}"
        key="${src%/*}|${t_album[$i]}"
        aartist="${t_aartist[$i]}"
        if [[ -z "$aartist" ]]; then
            if (( ${group_count[$key]:-0} > 1 )); then
                aartist="Various Artists"
            else
                aartist="${t_artist[$i]}"
            fi
        fi
        multidisc=false
        (( ${group_maxdisc[$key]:-0} > 1 )) && multidisc=true
        MUSIC_ARTIST="${t_artist[$i]}"; MUSIC_ALBUM="${t_album[$i]}"; MUSIC_TITLE="${t_title[$i]}"
        MUSIC_TRACK="${t_track[$i]}"; MUSIC_DISC="${t_disc[$i]}"; MUSIC_YEAR="${t_year[$i]}"
        MUSIC_GENRE="${t_genre[$i]}"; MUSIC_FILE_STEM="$stem"
        _music_dest_relpath_set "$ext_lc" "$aartist" "$multidisc"; relpath="$MUSIC_RELPATH"
        dest="$dest_root/$relpath"
        dests[i]="$dest"
        if [[ "$dest" == "$src" ]]; then
            status[i]=inplace; inplace=$(( inplace + 1 ))
        elif { [[ "${MUSIC_OFFLINE:-false}" == true ]] && [[ -n "${MUSIC_KNOWN[$dest]:-}" ]]; } || { [[ "${MUSIC_OFFLINE:-false}" != true ]] && [[ -e "$dest" ]]; } || [[ -n "${taken[$dest]:-}" ]]; then
            status[i]=conflict; conflict=$(( conflict + 1 ))
        else
            status[i]=move; taken[$dest]=1; tomove=$(( tomove + 1 ))
        fi
    done

}

# Plan (and with apply=true, carry out) moving every tagged audio file under a
# folder to MUSIC_PATTERN beneath MUSIC_DEST (default: the same folder). Files
# with no tags at all are left alone; a file whose target exists, or that
# another file also maps to, is skipped. When a folder's audio all lands in one
# album folder, its cover image comes along. Moves are recorded for undo.
# Args: $1 - directory, $2 - apply (true = move; default false)
music_organize() {
    local directory="${1%/}" apply="${2:-false}"
    [[ -z "$directory" ]] && directory="/"
    if ! command -v ffprobe >/dev/null 2>&1; then
        log_error "ffprobe is needed to read tags (sudo apt install ffmpeg)"
        return 1
    fi
    local dest_root="${MUSIC_DEST:-$directory}"
    dest_root="${dest_root%/}"

    # --- find the audio files
    local -a names=()
    local ext
    for ext in "${DEFAULT_AUDIO_EXTENSIONS[@]}"; do names+=(-o -iname "*.$ext"); done
    local -a files=()
    local f
    while IFS= read -r -d '' f; do files+=("$f")
    done < <(find "$directory" -type f ! -path "*/${VMGR_TRASH_DIR:-.vmgr-trash}/*" \( "${names[@]:1}" \) -print0 | sort -z)
    local -a LOCAL_FILES=("${files[@]}")
    drop_online_only "$directory" "audio file"
    files=("${LOCAL_FILES[@]}")

    if (( ${#files[@]} == 0 )); then
        echo -e "${COLOR_BOLD}No audio files found in $directory${COLOR_RESET}"
        return 0
    fi
    log_info "Reading tags from ${#files[@]} audio file(s) in: $directory"

    # --- read every file's tags
    local -a t_artist=() t_aartist=() t_album=() t_title=() t_track=() t_disc=() t_year=() t_genre=()
    local i n=${#files[@]} base stem key
    local start=$SECONDS
    for (( i = 0; i < n; i++ )); do
        music_read_tags "${files[$i]}" || true
        t_artist[i]="$MUSIC_ARTIST"; t_aartist[i]="$MUSIC_ALBUMARTIST"; t_album[i]="$MUSIC_ALBUM"
        t_title[i]="$MUSIC_TITLE"; t_track[i]="$MUSIC_TRACK"; t_disc[i]="$MUSIC_DISC"
        t_year[i]="$MUSIC_YEAR"; t_genre[i]="$MUSIC_GENRE"
        declare -F ui_progress >/dev/null && [[ -t 1 ]] && ui_progress "$(( i + 1 ))" "$n" "Reading tags" 2>/dev/null
    done
    progress_break 2>/dev/null

    # --- decide each destination
    local -a dests=() status=()
    local untagged=0 inplace=0 conflict=0 tomove=0 suspect=0
    _music_decide "$dest_root"

    # --- report
    echo ""
    local shown=0 limit=25
    [[ "$VERBOSE" == true ]] && limit=100000
    for (( i = 0; i < n; i++ )); do
        [[ "${status[$i]}" == move || "${status[$i]}" == conflict ]] || continue
        (( shown >= limit )) && break
        shown=$(( shown + 1 ))
        if [[ "${status[$i]}" == conflict ]]; then
            printf '  %s!%s %s\n      %sexists or is taken: %s%s\n' "${COLOR_YELLOW}" "${COLOR_RESET}" "${files[$i]#"$directory"/}" "${UI_DIM:-}" "${dests[$i]#"$dest_root"/}" "${COLOR_RESET}"
        else
            printf '  %s\n      -> %s\n' "${files[$i]#"$directory"/}" "${dests[$i]#"$dest_root"/}"
        fi
    done
    (( tomove + conflict > shown )) && echo "  ... and $(( tomove + conflict - shown )) more (--verbose lists all)"
    echo ""
    echo -e "${COLOR_BOLD}${n} audio files: ${tomove} to move, ${inplace} already in place, ${conflict} conflicts, ${untagged} without tags${suspect:+$([[ $suspect -gt 0 ]] && echo ", $suspect with unreadable tags")}${COLOR_RESET}"
    STATS[files_processed]=$(( ${STATS[files_processed]:-0} + n ))

    if (( tomove == 0 )); then return 0; fi
    if [[ "$apply" != true ]]; then
        STATS[files_previewed]=$(( ${STATS[files_previewed]:-0} + tomove ))
        echo -e "${COLOR_YELLOW}Report only. Run again with --apply to move them (Undo puts them back).${COLOR_RESET}"
        return 0
    fi
    if [[ "$DRY_RUN" == true ]]; then
        STATS[files_previewed]=$(( ${STATS[files_previewed]:-0} + tomove ))
        echo -e "${COLOR_YELLOW}[DRY RUN]${COLOR_RESET} Nothing moved."
        return 0
    fi

    # --- apply
    local moved=0 failed=0 sdir ddir s
    # per source folder: the one album folder all its audio goes to ("*" if several, or
    # some file stays behind)
    local -A src_target=() src_total=()
    for (( i = 0; i < n; i++ )); do
        sdir="${files[$i]%/*}"
        src_total[$sdir]=1
        if [[ "${status[$i]}" == move || "${status[$i]}" == inplace ]]; then ddir="${dests[$i]%/*}"; else ddir="*"; fi
        if [[ -z "${src_target[$sdir]:-}" ]]; then src_target[$sdir]="$ddir"
        elif [[ "${src_target[$sdir]}" != "$ddir" ]]; then src_target[$sdir]="*"; fi
    done
    for (( i = 0; i < n; i++ )); do
        [[ "${status[$i]}" == move ]] || continue
        src="${files[$i]}"; dest="${dests[$i]}"
        mkdir -p -- "$(dirname "$dest")" 2>/dev/null && mv -n -- "$src" "$dest" 2>/dev/null && [[ ! -e "$src" ]] || {
            failed=$(( failed + 1 )); log_error "Could not move: ${src#"$directory"/}"; continue; }
        undo_record "$src" "$dest"
        moved=$(( moved + 1 ))
    done

    # cover images follow when every file of the source folder went to one album folder
    local covers=0 d tgt
    for sdir in "${!src_target[@]}"; do
        tgt="${src_target[$sdir]}"
        [[ "$tgt" != "*" && "$tgt" != "$sdir" ]] || continue
        for s in "${_MUSIC_SIDECARS[@]}"; do
            [[ -f "$sdir/$s" && ! -e "$tgt/$s" ]] || continue
            if mv -n -- "$sdir/$s" "$tgt/$s" 2>/dev/null && [[ ! -e "$sdir/$s" ]]; then
                undo_record "$sdir/$s" "$tgt/$s"; covers=$(( covers + 1 ))
            fi
            break
        done
    done

    # tidy folders the move emptied (never the scanned folder itself)
    for sdir in "${!src_total[@]}"; do
        d="$sdir"
        while [[ "$d" != "$directory" && "$d" == "$directory"/* ]] && rmdir -- "$d" 2>/dev/null; do d="$(dirname "$d")"; done
    done

    local note=""
    (( failed > 0 )) && note=", $failed failed"
    (( covers > 0 )) && note+=", $covers cover image(s) moved along"
    echo -e "${COLOR_BOLD}Moved $moved audio file(s)${note}.${COLOR_RESET} Undo with the Utilities menu or --undo-organize."
    STATS[files_moved]=$(( ${STATS[files_moved]:-0} + moved ))
    return 0
}

################################################################################
# OFFLINE PLANNING (for a drive that keeps dropping)
################################################################################
#
# `catalog` records every file's tags (and cover images) while the drive is up.
# music_plan then works out the whole reorganization from the catalog alone, so
# the drive does not need to be connected, and writes it to a plan file.
# plan-apply (lib/plan.sh) carries it out whenever the drive is back.

# Build a plan from the catalog, without touching the drive.
# Args: $1 - folder path (need not be reachable), $2 - plan file to write
music_plan() {
    local directory="${1%/}" planfile="$2"
    command -v jq >/dev/null 2>&1 || { log_error "jq is needed for planning"; return 1; }
    [[ -f "${CATALOG_DB:-}" && -f "${CATALOG_DRIVES_DB:-}" ]] || { log_error "No catalog yet: run  catalog <folder>  while the drive is connected"; return 1; }
    PLAN_DRIVE_ID=""; PLAN_MOUNT=""; PLAN_PREFIX=""
    _plan_resolve_catalog_path "$directory" || { log_error "No cataloged drive holds: $directory (catalog it first)"; return 1; }
    local root="$PLAN_MOUNT/${PLAN_PREFIX%/}"; root="${root%/}"
    local dest_root="${MUSIC_DEST:-$root}"; dest_root="${dest_root%/}"

    local -a files=() t_artist=() t_aartist=() t_album=() t_title=() t_track=() t_disc=() t_year=() t_genre=()
    local -A sidecar=()
    declare -gA MUSIC_KNOWN=()
    local rel artist aartist album title track disc year genre mtype fname
    local i=0 untagged_catalog=0 total_audio=0
    local sidecar_re; sidecar_re="$(printf '%s|' "${_MUSIC_SIDECARS[@]}")"; sidecar_re="${sidecar_re%|}"
    while IFS=$'\x1f' read -r rel mtype artist aartist album title track disc year genre fname; do
        MUSIC_KNOWN["$PLAN_MOUNT/$rel"]=1
        if [[ "$mtype" == image ]]; then
            [[ "${fname,,}" =~ ^($sidecar_re)$ ]] && sidecar["$PLAN_MOUNT/$rel"]=1
            continue
        fi
        [[ "$mtype" == audio ]] || continue
        [[ "$rel" == "$PLAN_PREFIX"* ]] || continue
        total_audio=$(( total_audio + 1 ))
        files[i]="$PLAN_MOUNT/$rel"; t_artist[i]="$artist"; t_aartist[i]="$aartist"; t_album[i]="$album"
        t_title[i]="$title"; t_track[i]="$track"; t_disc[i]="$disc"; t_year[i]="$year"; t_genre[i]="$genre"
        i=$(( i + 1 ))
    done < <(jq -r --arg d "$PLAN_DRIVE_ID" '
        select(.drive_id == $d)
        | [.relative_path, .media_type, (.artist // ""), (.album_artist // ""), (.album // ""), (.title // ""),
           (.track // "" | tostring), (.disc // "" | tostring), (.year // "" | tostring), (.genre // ""), .filename]
        | join("\u001f")' <(grep '^{"video_id"' "$CATALOG_DB" | sed 's/,$//'))
    local n=${#files[@]}
    if (( n == 0 )); then
        log_warning "The catalog has no audio files under: $directory"
        return 0
    fi
    if [[ "${CATALOG_INCLUDE_METADATA:-true}" != true ]]; then :; fi

    local -a dests=() status=()
    local untagged=0 inplace=0 conflict=0 tomove=0 suspect=0
    MUSIC_OFFLINE=true
    _music_decide "$dest_root"
    MUSIC_OFFLINE=false

    # Which source folders send all their audio to one album folder (cover images follow)
    local -A src_target=()
    local sdir ddir
    for (( i = 0; i < n; i++ )); do
        sdir="${files[$i]%/*}"
        if [[ "${status[$i]}" == move || "${status[$i]}" == inplace ]]; then ddir="${dests[$i]%/*}"; else ddir="*"; fi
        if [[ -z "${src_target[$sdir]:-}" ]]; then src_target[$sdir]="$ddir"
        elif [[ "${src_target[$sdir]}" != "$ddir" ]]; then src_target[$sdir]="*"; fi
    done

    mkdir -p -- "$(dirname "$planfile")" 2>/dev/null
    {
        echo "# vmgr music plan"
        echo "# created: $(date '+%Y-%m-%d %H:%M:%S')"
        echo "# source-root: $root"
        echo "# dest-root: $dest_root"
        echo "# type: music"
        echo "# cleanup-empty: yes"
        echo "# pattern: ${MUSIC_PATTERN}"
        echo "# format: source<TAB>destination (both relative to their root)"
        local sc sname
        for (( i = 0; i < n; i++ )); do
            [[ "${status[$i]}" == move ]] || continue
            printf '%s\t%s\n' "${files[$i]#"$root"/}" "${dests[$i]#"$dest_root"/}"
        done
        for sc in "${!sidecar[@]}"; do
            sdir="$(dirname "$sc")"; ddir="${src_target[$sdir]:-}"
            [[ -n "$ddir" && "$ddir" != "*" && "$ddir" != "$sdir" ]] || continue
            [[ -z "${MUSIC_KNOWN[$ddir/${sc##*/}]:-}" ]] || continue
            printf '%s\t%s\n' "${sc#"$root"/}" "${ddir#"$dest_root"/}/${sc##*/}"
            unset 'src_target[$sdir]'   # one cover per folder
        done
    } > "$planfile"

    echo ""
    echo -e "${COLOR_BOLD}${n} audio files in the catalog: ${tomove} to move, ${inplace} already in place, ${conflict} conflicts, ${untagged} without tags${suspect:+$([[ $suspect -gt 0 ]] && echo ", $suspect with unreadable tags")}${COLOR_RESET}"
    echo -e "Plan written to: ${COLOR_BOLD}$planfile${COLOR_RESET} ($(grep -vc '^#' "$planfile") moves)"
    echo "Review it, then run   plan-apply $planfile   when the drive is connected."
    return 0
}

# Module loaded successfully
return 0
