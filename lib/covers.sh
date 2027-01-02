#!/bin/bash

################################################################################
#
# VIDEO MANAGER ULTIMATE - COVER ART MODULE
#
# Reports which folders have a cover image (folder.jpg by default) and which
# do not. Report only unless COVER_MAKE is on;
# existing files are never overwritten.
#
# Settings (see core.sh, saved in config profiles):
#   COVER_FILENAMES        Comma-separated names that count as a cover
#   COVER_CASE_INSENSITIVE Match Folder.JPG, FOLDER.jpg ...
#   COVER_LEAF_ONLY        Only check folders with no subfolders
#   COVER_REQUIRE_VIDEOS   Only check folders that directly hold a video
#   COVER_SHOW_PRESENT     Also list the folders that already have a cover
#   COVER_REPORT_FILE      Also write the missing folders to this file
#   COVER_MAKE             Create the missing covers (frame from the first video,
#                          or a conversion of folder.png); honors --dry-run
#   COVER_FRAME_PERCENT    Where in the video to take the frame (default 10)
#   COVER_WIDTH            Width in pixels of a created cover (0 = original)
#   COVER_QUALITY          ffmpeg JPEG quality, 2 (best) to 31 (default 3)
#   COVER_FETCH            Look the folder name up on ThePornDB first and save the
#                          front and back covers (needs curl, jq and an API token)
#   COVER_BACK_FILENAME    Name of the saved back cover (default 2.jpg)
#   COVER_TPDB_TOKEN_FILE  File holding the API token (TPDB_TOKEN overrides it)
#   COVER_FETCH_DELAY      Seconds to wait between searches (default 1)
#   TPDB_CHOOSE            Ask which movie it is when a match is unclear
#
# Dependencies: core.sh, logging.sh, utils.sh
# Module: covers.sh
#
################################################################################

# Create a cover for ONE folder. Prefers converting an existing image of the
# same name in another format (folder.png -> folder.jpg); otherwise grabs a
# frame from the folder's first video. Never overwrites an existing file.
# Args: $1 - folder. Prints one line; returns 0 created/would create, 1 nothing
# to make it from, 2 ffmpeg failed.
_cover_make_one() {
    local dir="$1" rel="${1#"$COVER_ROOT"/}"
    [[ "$rel" == "$1" ]] && rel="$1"
    local target_name="${COVER_FILENAMES%%,*}"
    target_name="${target_name// /}"
    local target="$dir/$target_name" base="${target_name%.*}"
    local f lower source="" kind="" online=""

    # An image with the cover's name but another extension
    for f in "$dir"/*; do
        [[ -f "$f" ]] || continue
        lower="${f##*/}"; lower="${lower,,}"
        case "$lower" in
            "${base,,}.png"|"${base,,}.jpeg"|"${base,,}.webp"|"${base,,}.bmp")
                is_online_only "$f" && { online="$f"; continue; }
                source="$f"; kind="converted from ${f##*/}"; break ;;
        esac
    done
    # Otherwise the first video in the folder
    if [[ -z "$source" ]]; then
        for f in "$dir"/*; do
            [[ -f "$f" && "${f##*/}" != .* ]] || continue
            is_video_file "$f" && is_online_only "$f" && { online="$f"; continue; }
            if is_video_file "$f"; then source="$f"; kind="frame at ${COVER_FRAME_PERCENT}% of ${f##*/}"; break; fi
        done
    fi
    if [[ -z "$source" && -n "$online" ]]; then
        echo -e "  ${COLOR_YELLOW}online-only, not downloaded for a cover:${COLOR_RESET} $rel"
        return 1
    fi
    if [[ -z "$source" ]]; then
        echo -e "  ${COLOR_YELLOW}no video or image to make it from:${COLOR_RESET} $rel"
        return 1
    fi
    if [[ "$DRY_RUN" == true ]]; then
        echo -e "  ${COLOR_YELLOW}[DRY RUN]${COLOR_RESET} Would create $target_name ($kind): $rel"
        return 0
    fi

    local ss="" dur tmp="$dir/.vmgr-cover.$$.jpg" err="" rc
    if [[ "$kind" == frame* ]]; then
        dur=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$source" 2>/dev/null </dev/null | head -n1)
        ss=$(awk -v d="${dur:-0}" -v p="$COVER_FRAME_PERCENT" 'BEGIN { printf "%.2f", (d > 0 ? d * p / 100 : 5) }')
    fi
    err=$(_cover_encode "$source" "$tmp" "$ss"); rc=$?

    # Unreadable video: use the thumbnail saved next to it (video.mp4.jpg), if any
    if (( rc != 0 )) && [[ "$kind" == frame* ]]; then
        local thumb
        for thumb in "$source.jpg" "$source.jpeg" "${source%.*}.jpg" "${source%.*}.jpeg"; do
            if [[ -f "$thumb" ]] && ! is_online_only "$thumb"; then
                err=$(_cover_encode "$thumb" "$tmp" ""); rc=$?
                (( rc == 0 )) && kind="video unreadable, used its thumbnail ${thumb##*/}"
                break
            fi
        done
    fi

    if (( rc == 0 )) && mv -n -- "$tmp" "$target" 2>/dev/null; then
        rm -f "$tmp" 2>/dev/null
        echo -e "  ${COLOR_GREEN}created${COLOR_RESET} $target_name ($kind): $rel"
        return 0
    fi
    rm -f "$tmp" 2>/dev/null
    err="${err##*$'\n'}"
    echo -e "  ${COLOR_RED}failed${COLOR_RESET} to create $target_name from ${source##*/}${err:+ ($err)}: $rel"
    return 2
}

# ffmpeg: write one JPEG from an image or from one video frame.
# Args: $1 source, $2 output, $3 seek seconds (empty for an image). Prints the
# last ffmpeg error line on failure. -ss is only for video: on a JPEG it makes
# ffmpeg write an empty file without any error. -update 1: a % in the path is just a %.
_cover_encode() {
    local src="$1" out="$2" ss="${3:-}" msg
    local -a seek=() vf=()
    [[ -n "$ss" ]] && seek=(-ss "$ss")
    (( ${COVER_WIDTH:-0} > 0 )) && vf=(-vf "scale=min(${COVER_WIDTH}\\,iw):-2")
    msg=$(ffmpeg -v error -y "${seek[@]}" -i "$src" -frames:v 1 "${vf[@]}" -q:v "${COVER_QUALITY:-3}" -update 1 "$out" 2>&1 </dev/null)
    if [[ -s "$out" ]]; then return 0; fi
    rm -f "$out" 2>/dev/null
    printf '%s\n' "${msg:-no frame written}"
    return 1
}

# ── Fetching covers from ThePornDB ────────────────────────────────────────────

COVER_TPDB_API="https://api.theporndb.net"
COVER_TPDB_CDN="https://cdn.theporndb.net/"

_cover_token_file() { printf '%s' "${COVER_TPDB_TOKEN_FILE:-$HOME/.config/vmgr/tpdb_token}"; }

_cover_token() {
    local t="${TPDB_TOKEN:-}" f
    f="$(_cover_token_file)"
    [[ -z "$t" && -r "$f" ]] && t=$(tr -d '[:space:]' < "$f")
    printf '%s' "$t"
}

# Turn a folder or file name into search words: no [tags] or (year), and nothing from
# the first quality marker on (what follows is release noise)
_cover_query() {
    local word out=""
    local -a words=()
    read -ra words <<< "$(printf '%s' "$1" | sed -E 's/\[[^]]*\]/ /g; s/\([^)]*\)/ /g; s/[._]+/ /g')"
    for word in "${words[@]}"; do
        case "${word,,}" in
            360p|480p|540p|720p|1080p|2160p|4k|uhd|web-dl|webrip|bdrip|dvdrip|x264|x265|h264|h265|hevc|xxx|x264-*|x265-*|h264-*|h265-*|hevc-*)
                [[ -n "$out" ]] && break ;;
            *) out+="${out:+ }$word" ;;
        esac
    done
    printf '%s' "$out"
}

# Comparison form of a title: lower case, "&" as "and", no leading zeros on numbers,
# letters and digits only
_cover_norm() {
    local t="${1,,}"
    t="${t//\&/and}"
    while [[ "$t" =~ ^(.*[^0-9])?0+([0-9].*)$ ]]; do t="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"; done
    printf '%s' "${t//[^[:alnum:]]/}"
}

# Search movies, or read one by its id. Args: $1 query (or "id:<id>"), $2 file for the
# reply. Prints the HTTP status. The token goes to curl on stdin so it never shows in
# the process list.
_cover_api_search() {
    local -a what=(-G --data-urlencode "q=$1" --data-urlencode "per_page=25" "$COVER_TPDB_API/movies")
    [[ "$1" == id:* ]] && what=("$COVER_TPDB_API/movies/${1#id:}")
    printf 'header = "Authorization: Bearer %s"\n' "$(_cover_token)" |
        curl -sS -m 30 -K - -A vmgr -H 'Accept: application/json' \
             -o "$2" -w '%{http_code}' "${what[@]}" 2>/dev/null
}

# ── Matching a name to a ThePornDB movie ──────────────────────────────────────

TPDB_HIT=""                      # the matched movie, one line of JSON
TPDB_COUNT=0                     # how many titles matched
TPDB_CHOOSE="${TPDB_CHOOSE:-false}"   # ask which movie it is when the match is unclear
TPDB_ASKED=0                     # searches made, to space them out
declare -gA TPDB_CACHE=()        # name -> movies found (a preview, then the real run)
declare -gA TPDB_CHOSEN=()       # name -> the movie picked by hand ("-" for none)

# The movie picker's screen. Reads TPDB_PICK (JSON lines) and TPDB_PICK_NAME.
_tpdb_pick_menu() {
    show_header
    ui_title "WHICH MOVIE IS THIS?"
    printf '  %s\n\n' "$TPDB_PICK_NAME"
    local i title info
    for i in "${!TPDB_PICK[@]}"; do
        IFS=$'\x1f' read -r title info <<< "$(jq -r '
            (.title // "?") + (if (.date // "" | test("^(19[89]|20|197[1-9])")) then " (" + .date[0:4] + ")" else "" end)
            + "\u001f" + ([.site.name?, (if (.duration // 0) > 0 then "\(.duration / 60 | floor) min" else empty end),
              ([.performers[0:2][]?.name] | join(", "))] | map(select(. != null and . != "")) | join(" · "))' <<< "${TPDB_PICK[$i]}")"
        ui_item "$(( i + 1 ))" "$title" "${info%$'\r'}"
    done
    echo ""
    if (( ${#TPDB_ART[@]} > 0 )); then
        (( ${TPDB_ART_FITS:-0} )) && printf '%s\n' "${TPDB_ART[@]}" ""
        if [[ "$UI_SIXEL" == on ]]; then ui_item V "Look at the covers larger"
        elif (( ! ${TPDB_ART_FITS:-0} )); then ui_item V "Look at the covers"; fi
    fi
    ui_item S "None of these, skip it"
    ui_item X "Stop asking, skip all unclear ones" "" back
    ui_prompt
}

# Get the covers of the movies in TPDB_PICK, a row of small pictures $1 lines high with
# their numbers underneath, into TPDB_ART. Leaves it empty when they cannot be shown.
_tpdb_art() {
    local rows="$1" cols work i n=${#TPDB_PICK[@]} width url line r
    local -a cells=()
    local sixel=0 pictures="" sizes='.small? // .full?'
    TPDB_ART=()
    cols="$(tput cols 2>/dev/null || echo 80)"
    if ui_sixel_on; then
        sixel=1; sizes='.large? // .full? // .small?'
        # as large as lets all of them fit side by side
        r=$(( ((cols - 2) / n - 3) * 2 / 3 ))
        (( r >= 7 && r < rows )) && rows=$r
    fi
    UI_PIC_ROWS=$rows
    width=$(( rows * 3 / 2 + 1 ))
    (( n * (width + 2) + 2 > cols )) && n=$(( (cols - 2) / (width + 2) ))
    (( n > 0 )) || return 0
    if [[ "${TPDB_ART_FOR:-}" != "$TPDB_PICK_NAME" || ! -d "${TPDB_ART_DIR:-}" ]]; then
        [[ -n "${TPDB_ART_DIR:-}" ]] && rm -rf -- "$TPDB_ART_DIR"
        TPDB_ART_DIR="$(mktemp -d)" || return 0
        TPDB_ART_FOR="$TPDB_PICK_NAME"
        for i in "${!TPDB_PICK[@]}"; do
            url="$(jq -r ".background | $sizes // \"\"" <<< "${TPDB_PICK[$i]}" | tr -d '\r')"
            [[ "$url" == "$COVER_TPDB_CDN"* ]] || continue
            curl -sSf -m 15 -A vmgr -o "$TPDB_ART_DIR/$i" "$url" 2>/dev/null </dev/null &
        done
        wait
    fi
    for (( r = 0; r <= rows; r++ )); do TPDB_ART[$r]=$'\033[K'; done     # the pictures have gaps between them
    local any=0
    for (( i = 0; i < n; i++ )); do
        cells=()
        if (( sixel )) && [[ -s "$TPDB_ART_DIR/$i" ]] && ui_sixel "$TPDB_ART_DIR/$i" "$width" "$rows"; then
            printf -v line '\033[%dG%s' $(( 3 + i * (width + 2) )) "$UI_SIXEL_DATA"
            pictures+=$'\0337'$'\033['"${rows}A$line"$'\0338'; any=1
        elif [[ -s "$TPDB_ART_DIR/$i" ]] && ui_picture "$TPDB_ART_DIR/$i" "$width" "$rows"; then cells=("${UI_PIC[@]}"); any=1
        else cells=("" "" "  no cover"); fi
        for (( r = 0; r < rows; r++ )); do
            printf -v line '\033[%dG%s%s' $(( 3 + i * (width + 2) )) "${cells[$r]:-}" "$COLOR_RESET"
            TPDB_ART[$r]+="$line"
        done
        _ui_pill " $(( i + 1 )) " "$UI_CHIP" line
        printf -v line '\033[%dG%s' $(( 3 + i * (width + 2) + width / 2 - 2 )) "$line"
        TPDB_ART[$rows]+="$line"
    done
    # real pictures go last, on the line with the numbers: text written later erases them
    TPDB_ART[$rows]+="$pictures"
    (( any )) || TPDB_ART=()
}

# The covers as large as the window allows
_tpdb_art_menu() {
    printf '  %s%s%s\n\n' "$UI_TITLE" "$TPDB_PICK_NAME" "$COLOR_RESET"
    printf '%s\n' "${TPDB_ART[@]}"
    ui_prompt "Number of the movie, any other key goes back"
}

# The numbers in $1 without a year in brackets, "Movie 06 (2019)" -> " 6", into $2
_tpdb_numbers() {
    local _t="$1" _n="" _year='\((19|20)[0-9][0-9]\)'
    while [[ "$_t" =~ $_year ]]; do _t="${_t/"${BASH_REMATCH[0]}"/ }"; done
    while [[ "$_t" =~ ([0-9]+)(.*) ]]; do _n+=" $(( 10#${BASH_REMATCH[1]} ))"; _t="${BASH_REMATCH[2]}"; done
    printf -v "$2" '%s' "$_n"
}

# The item of the movie picker to start on, into $1: the first movie with the same numbers
# in its title (part 16 is not part 9), or "None of these" when there is none.
_tpdb_pick_start() {
    local _want _have _i _title
    _tpdb_numbers "${TPDB_PICK_NAME##*/}" _want
    printf -v "$1" '%s' S
    for _i in "${!TPDB_PICK[@]}"; do
        _title="$(jq -r '.title // ""' <<< "${TPDB_PICK[$_i]}" | tr -d '\r')"
        _tpdb_numbers "$_title" _have
        [[ "$_have" == "$_want" ]] && { printf -v "$1" '%s' $(( _i + 1 )); return 0; }
    done
    return 0
}

# Ask which of the movies in TPDB_PICK it is. Sets TPDB_HIT; returns 1 when none.
_tpdb_pick() {
    local choice start rows=0 room=0 TPDB_ART=() TPDB_ART_FITS=0
    _tpdb_pick_start start
    if [[ -t 1 ]] && ui_pictures_on; then
        rows="$(tput lines 2>/dev/null || echo 24)"
        room=$(( rows - 19 - ${#TPDB_PICK[@]} ))
        ui_sixel_on && room=$(( room - 1 ))      # the line for the larger covers
        (( room > 14 )) && room=14
        (( room >= 7 )) && TPDB_ART_FITS=1 || room=7
        printf '  %sGetting the covers...%s\n' "$UI_DIM" "$COLOR_RESET"
        _tpdb_art "$room"
    fi
    while true; do
        ui_pick choice _tpdb_pick_menu "$start" || { TPDB_CHOOSE=false; return 1; }
        case "$choice" in
            s|S) return 1 ;;
            v|V)
                (( ${#TPDB_ART[@]} > 0 )) || continue
                _tpdb_art $(( rows - 7 ))
                ui_pick choice _tpdb_art_menu || return 1
                _tpdb_art "$room"
                if [[ "$choice" == [1-9] && -n "${TPDB_PICK[$(( choice - 1 ))]:-}" ]]; then TPDB_HIT="${TPDB_PICK[$(( choice - 1 ))]}"; return 0; fi
                ;;
            x|X|ESC) TPDB_CHOOSE=false; return 1 ;;
            [1-9]) if [[ -n "${TPDB_PICK[$(( choice - 1 ))]:-}" ]]; then TPDB_HIT="${TPDB_PICK[$(( choice - 1 ))]}"; return 0; fi ;;
        esac
    done
}

# Ask ThePornDB. Args: $1 query (or id:<id>), $2 name to show in messages. Sets
# TPDB_ROWS, one movie per line. Returns 0, 3 (error) or 4 (stop asking).
_tpdb_ask() {
    local reply code
    TPDB_ROWS=""
    (( TPDB_ASKED++ > 0 )) && sleep "${COVER_FETCH_DELAY:-1}"
    reply=$(mktemp) || return 3
    code=$(_cover_api_search "$1" "$reply")
    case "$code" in
        200) ;;
        401|403) rm -f "$reply"; log_error "ThePornDB refused the request (HTTP $code). Check the token in $(_cover_token_file)"; return 4 ;;
        429) rm -f "$reply"; log_error "ThePornDB says too many requests. Try again later."; return 4 ;;
        *) rm -f "$reply"; echo -e "  ${COLOR_RED}search failed${COLOR_RESET} (HTTP ${code:-none}): $2"; return 3 ;;
    esac
    if ! TPDB_ROWS=$(jq -c '.data | if type == "array" then .[] else . end' "$reply" 2>/dev/null); then
        rm -f "$reply"
        echo -e "  ${COLOR_RED}search failed${COLOR_RESET} (unreadable reply): $2"
        return 3
    fi
    rm -f "$reply"
}

# Find the movie a name stands for. Only an exact title match counts, unless
# TPDB_CHOOSE is on: then an unclear one is asked about.
# Args: $1 name, $2 how to call it in messages, $3 "cover" to want one with a cover
# Returns 0 (TPDB_HIT set), 1 no match, 2 several (TPDB_COUNT), 3 error, 4 stop asking.
_tpdb_lookup() {
    local name="$1" rel="$2" need="${3:-}" query want year="" rows rc row
    TPDB_HIT=""; TPDB_COUNT=0
    if [[ -n "${TPDB_CHOSEN[$name]:-}" ]]; then
        [[ "${TPDB_CHOSEN[$name]}" == - ]] && return 1
        TPDB_HIT="${TPDB_CHOSEN[$name]}"; return 0
    fi
    query="$(_cover_query "$name")"
    [[ "$name" =~ \((19|20)[0-9][0-9]\) ]] && year="${BASH_REMATCH[0]//[()]/}"
    # Some.Title.2025.1080p: a year at the end is the release year
    if [[ -z "$year" && "$query" =~ ^(.+)\ ((19|20)[0-9][0-9])$ ]]; then
        query="${BASH_REMATCH[1]}"; year="${BASH_REMATCH[2]}"
        want="$(_cover_norm "$query $year")"
    fi
    [[ -z "$(_cover_norm "$query")" ]] && return 1
    if [[ -n "${TPDB_CACHE[$name]+set}" ]]; then
        rows="${TPDB_CACHE[$name]}"
    else
        _tpdb_ask "$query" "$rel"; rc=$?
        (( rc != 0 )) && return $rc
        rows="$TPDB_ROWS"
        TPDB_CACHE["$name"]="$rows"
    fi

    local -a hits=() same_year=() other=()
    local title date front with_year="${want:-}"
    want="$(_cover_norm "$query")"
    while IFS=$'\x1f' read -r title date front row; do
        [[ -n "$row" ]] || continue
        if [[ "$need" == cover && -z "$front" ]]; then continue; fi
        title="$(_cover_norm "$title")"
        if [[ "$title" == "$want" || ( -n "$with_year" && "$title" == "$with_year" ) ]]; then
            hits+=("$row")
            [[ -n "$year" && "$date" == "$year"* ]] && same_year+=("$row")
        else
            other+=("$row")
        fi
    done < <([[ -n "$rows" ]] && jq -r '[.title // "", .date // "", .background.full? // "", tojson] | join("\u001f")' <<< "$rows" | tr -d '\r')
    (( ${#same_year[@]} > 0 )) && hits=("${same_year[@]}")
    TPDB_COUNT=${#hits[@]}
    if (( TPDB_COUNT == 1 )); then TPDB_HIT="${hits[0]}"; return 0; fi

    if [[ "$TPDB_CHOOSE" == true ]] && (( TPDB_COUNT + ${#other[@]} > 0 )) && declare -F ui_pick >/dev/null; then
        TPDB_PICK=("${hits[@]}" "${other[@]}")
        TPDB_PICK=("${TPDB_PICK[@]:0:9}")
        TPDB_PICK_NAME="$rel"
        _tpdb_pick; rc=$?
        [[ -n "${TPDB_ART_DIR:-}" ]] && rm -rf -- "$TPDB_ART_DIR"
        TPDB_ART_DIR=""
        if (( rc == 0 )); then TPDB_CHOSEN["$name"]="$TPDB_HIT"; return 0; fi
        TPDB_CHOSEN["$name"]="-"
        return 1
    fi
    (( TPDB_COUNT == 0 )) && return 1
    return 2
}

# The id a details file (movie.nfo) saved by vmgr holds, or nothing
_tpdb_saved_id() {
    [[ -r "$1/movie.nfo" ]] || return 0
    sed -nE 's#.*<uniqueid type="theporndb"[^>]*>([0-9a-fA-F-]{36})</uniqueid>.*#\1#p' "$1/movie.nfo" | head -n 1
}

# The video in a folder when there is exactly one, else nothing
_only_video_in() {
    local f found=""
    for f in "$1"/*; do
        [[ -f "$f" ]] && is_video_file "$f" || continue
        [[ -n "$found" ]] && return 0
        found="$f"
    done
    printf '%s' "$found"
}

# Find the movie in a folder: by its saved id, by the folder name, then by the name of
# its only video. Args and result as _tpdb_lookup, with a folder instead of a name.
_tpdb_lookup_dir() {
    local dir="$1" rel="$2" need="${3:-}" id rc video stem
    id="$(_tpdb_saved_id "$dir")"
    if [[ -n "$id" ]]; then
        if [[ -z "${TPDB_CHOSEN[$dir]:-}" ]]; then
            _tpdb_ask "id:$id" "$rel"; rc=$?
            (( rc == 4 )) && return 4
            (( rc == 0 )) && [[ -n "$TPDB_ROWS" ]] && TPDB_CHOSEN["$dir"]="$TPDB_ROWS"
        fi
        if [[ -n "${TPDB_CHOSEN[$dir]:-}" ]]; then TPDB_HIT="${TPDB_CHOSEN[$dir]}"; return 0; fi
    fi
    video="$(_only_video_in "$dir")"; stem="${video##*/}"; stem="${stem%.*}"
    if [[ -n "$stem" && "$(_cover_norm "$(_cover_query "$stem")")" != "$(_cover_norm "$(_cover_query "${dir##*/}")")" ]]; then
        local ask="$TPDB_CHOOSE"
        TPDB_CHOOSE=false; _tpdb_lookup "${dir##*/}" "$rel" "$need"; rc=$?
        if (( rc == 1 )); then _tpdb_lookup "$stem" "$rel" "$need"; rc=$?; fi
        TPDB_CHOOSE="$ask"
        if (( rc == 0 || rc > 2 )) || [[ "$ask" != true ]]; then return $rc; fi
    fi
    _tpdb_lookup "${dir##*/}" "$rel" "$need"
}

# "Title" 2025, for messages. 1970-01-01 means the date is not known.
_tpdb_label() {
    jq -r '"\"" + (.title // "") + "\"" + (if (.date // "") == "1970-01-01" then "" else " " + (.date // "")[0:4] end)' <<< "$1" | tr -d '\r'
}

# Download one image to a new file. Args: $1 url, $2 target. JPEG only.
_cover_download() {
    local url="$1" target="$2" tmp="${2%/*}/.vmgr-cover.$$.jpg" code
    [[ "$url" == "$COVER_TPDB_CDN"* ]] || return 1
    code=$(curl -sS -m 60 -A vmgr -o "$tmp" -w '%{http_code}' "$url" 2>/dev/null </dev/null)
    if [[ "$code" == 200 && "$(head -c 3 "$tmp" 2>/dev/null | od -An -tx1 | tr -d ' \n')" == ffd8ff ]] &&
       mv -n -- "$tmp" "$target" 2>/dev/null && [[ ! -e "$tmp" ]]; then
        return 0
    fi
    rm -f "$tmp" 2>/dev/null
    return 1
}

# Look one folder up by name and save its covers. With $2 = back the front already
# exists and only the back is saved.
# Returns: 0 saved/would save, 1 no match (a frame may be used instead),
# 2 several matches, 3 download or search error, 4 stop asking (token or limit).
_cover_fetch_one() {
    local dir="$1" only="${2:-}" rel="${1#"$COVER_ROOT"/}" rc
    [[ "$rel" == "$1" ]] && rel="$1"
    _tpdb_lookup_dir "$dir" "$rel" cover; rc=$?
    if (( rc == 2 )); then
        echo -e "  ${COLOR_YELLOW}${TPDB_COUNT} titles match, skipped${COLOR_RESET} (add the year, like \"(2019)\", to the folder name, or use --choose): $rel"
    fi
    (( rc != 0 )) && return $rc
    _cover_save_hit "$dir" "$rel" "$TPDB_HIT" "$only"
}

# Save the covers of a matched movie. Args: folder, its name in messages, the movie
# (JSON), "back" for only the back cover. Returns 0, 1 (it has none) or 3 (failed).
_cover_save_hit() {
    local dir="$1" rel="$2" hit="$3" only="${4:-}" front back label
    front="$(jq -r '.background.full? // ""' <<< "$hit" | tr -d '\r')"
    back="$(jq -r '.background_back.full? // ""' <<< "$hit" | tr -d '\r')"
    label="$(_tpdb_label "$hit")"
    local target_name="${COVER_FILENAMES%%,*}" back_name="${COVER_BACK_FILENAME:-2.jpg}"
    target_name="${target_name// /}"
    if [[ "$only" == back ]]; then
        [[ -z "$back" ]] && return 1
        if [[ "$DRY_RUN" == true ]]; then
            echo -e "  ${COLOR_YELLOW}[DRY RUN]${COLOR_RESET} Would save $back_name from $label: $rel"
        elif _cover_download "$back" "$dir/$back_name"; then
            echo -e "  ${COLOR_GREEN}saved${COLOR_RESET} $back_name from $label: $rel"
        else
            echo -e "  ${COLOR_RED}failed${COLOR_RESET} to download the back cover: $rel"
            return 3
        fi
        return 0
    fi
    [[ -z "$front" ]] && return 1
    local both="$target_name"
    if [[ -z "$back" ]]; then both+=" (no back cover listed)"
    elif [[ -e "$dir/$back_name" ]]; then back=""; both+=" (kept the existing $back_name)"
    else both+=" and $back_name"; fi

    if [[ "$DRY_RUN" == true ]]; then
        echo -e "  ${COLOR_YELLOW}[DRY RUN]${COLOR_RESET} Would save $both from $label: $rel"
        return 0
    fi
    if ! _cover_download "$front" "$dir/$target_name"; then
        echo -e "  ${COLOR_RED}failed${COLOR_RESET} to download the cover: $rel"
        return 3
    fi
    if [[ -n "$back" ]] && ! _cover_download "$back" "$dir/$back_name"; then
        both="$target_name (the back cover failed to download)"
    fi
    echo -e "  ${COLOR_GREEN}saved${COLOR_RESET} $both from $label: $rel"
    return 0
}

# Report folders under a directory that lack a cover image
# Args: $1 - directory to scan
# Returns: 0 (report only)
check_cover_art() {
    local directory="${1%/}"
    [[ -z "$directory" ]] && directory="/"

    local -a wanted=() all_dirs=() missing=() present=()
    local name
    IFS=',' read -ra wanted <<< "${COVER_FILENAMES:-folder.jpg}"
    local i
    for i in "${!wanted[@]}"; do
        name="${wanted[$i]// /}"
        [[ "$COVER_CASE_INSENSITIVE" == true ]] && name="${name,,}"
        wanted[$i]="$name"
    done

    log_info "Looking for ${COVER_FILENAMES:-folder.jpg} in: $directory"

    # One pass over directories, one over files (cheap on network shares)
    local -A has_cover=() has_back=() has_video=() is_parent=()
    local back_wanted="${COVER_BACK_FILENAME:-2.jpg}" fetch="${COVER_FETCH:-false}"
    [[ "$COVER_CASE_INSENSITIVE" == true ]] && back_wanted="${back_wanted,,}"
    local dir file base
    while IFS= read -r -d '' dir; do
        all_dirs+=("$dir")
        is_parent["${dir%/*}"]=1
    done < <(find "$directory" -type d ! -path '*/.vmgr-trash*' -print0 | sort -z)

    while IFS= read -r -d '' file; do
        dir="${file%/*}"
        base="${file##*/}"
        [[ "$COVER_CASE_INSENSITIVE" == true ]] && base="${base,,}"
        [[ "$base" == "$back_wanted" ]] && has_back["$dir"]=1
        for name in "${wanted[@]}"; do
            if [[ "$base" == "$name" ]]; then
                has_cover["$dir"]=1
                break
            fi
        done
        if [[ "$COVER_REQUIRE_VIDEOS" == true && -z "${has_video[$dir]:-}" ]]; then
            is_video_file "$file" && has_video["$dir"]=1
        fi
    done < <(find "$directory" -type f ! -path '*/.vmgr-trash*' -print0)

    local checked=0 skipped=0
    local -a backless=()
    for dir in "${all_dirs[@]}"; do
        if [[ "$COVER_LEAF_ONLY" == true && -n "${is_parent[$dir]:-}" ]] ||
           [[ "$COVER_REQUIRE_VIDEOS" == true && -z "${has_video[$dir]:-}" ]]; then
            ((skipped++))
            continue
        fi
        ((checked++))
        if [[ -n "${has_cover[$dir]:-}" ]]; then
            present+=("$dir")
            [[ "$fetch" == true && -z "${has_back[$dir]:-}" ]] && backless+=("$dir")
        else
            missing+=("$dir")
        fi
    done

    STATS[covers_checked]=$checked
    STATS[covers_missing]=${#missing[@]}
    STATS[covers_backless]=${#backless[@]}
    STATS[covers_made]=0
    STATS[covers_backs]=0

    echo ""
    if [[ "$COVER_SHOW_PRESENT" == true && ${#present[@]} -gt 0 ]]; then
        echo -e "${COLOR_BOLD}${COLOR_GREEN}Have a cover:${COLOR_RESET}"
        printf '  %s\n' "${present[@]}"
        echo ""
    fi
    if [[ ${#missing[@]} -gt 0 ]]; then
        echo -e "${COLOR_BOLD}${COLOR_YELLOW}No cover yet (${COVER_FILENAMES:-folder.jpg}):${COLOR_RESET}"
        printf '  %s\n' "${missing[@]}"
        echo ""
    fi

    if [[ ${#backless[@]} -gt 0 ]]; then
        echo -e "${COLOR_BOLD}${COLOR_YELLOW}No back cover yet (${COVER_BACK_FILENAME:-2.jpg}):${COLOR_RESET}"
        printf '  %s\n' "${backless[@]}"
        echo ""
    fi

    if [[ -n "$COVER_REPORT_FILE" ]]; then
        if printf '%s\n' "${missing[@]}" > "$COVER_REPORT_FILE" 2>/dev/null; then
            log_info "Missing-cover list written to: $COVER_REPORT_FILE"
        else
            log_error "Could not write report: $COVER_REPORT_FILE"
        fi
    fi

    if [[ "$COVER_MAKE" == true ]] && (( ${#missing[@]} + ${#backless[@]} > 0 )); then
        local have_ff=true problem=""
        command -v ffmpeg >/dev/null 2>&1 && command -v ffprobe >/dev/null 2>&1 || have_ff=false
        if [[ "$fetch" == true ]]; then
            if ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
                problem="Fetching covers needs curl and jq. Install them first"
            elif [[ -z "$(_cover_token)" ]]; then
                problem="Fetching covers needs a ThePornDB API token in $(_cover_token_file)"
            fi
        elif [[ "$have_ff" == false ]]; then
            problem="Creating covers needs ffmpeg and ffprobe. Install them first (for example: sudo apt-get install ffmpeg)"
        fi
        if [[ -n "$problem" ]]; then
            log_error "$problem"
        else
            echo -e "${COLOR_BOLD}${COLOR_CYAN}Creating covers:${COLOR_RESET}"
            COVER_ROOT="$directory"
            local d made=0 nosrc=0 failed=0 unclear=0 rc extra="" stop=false
            for d in "${missing[@]}"; do
                if [[ "$fetch" == true ]]; then
                    _cover_fetch_one "$d"; rc=$?
                    case $rc in
                        0) ((made++)); continue ;;
                        2) ((unclear++)); continue ;;
                        3) ((failed++)); continue ;;
                        4) stop=true; break ;;
                    esac
                    # no match: fall back to a frame or folder.png
                    if [[ "$have_ff" == false ]]; then
                        echo -e "  ${COLOR_YELLOW}no match found:${COLOR_RESET} ${d#"$directory"/}"
                        ((nosrc++)); continue
                    fi
                fi
                _cover_make_one "$d"; rc=$?
                case $rc in 0) ((made++)) ;; 1) ((nosrc++)) ;; *) ((failed++)) ;; esac
            done
            local backs=0
            for d in "${backless[@]}"; do
                [[ "$stop" == true ]] && break      # refused or rate limited above
                _cover_fetch_one "$d" back; rc=$?
                case $rc in
                    0) ((backs++)) ;;
                    1) echo -e "  ${COLOR_YELLOW}no back cover found:${COLOR_RESET} ${d#"$directory"/}" ;;
                    2) ((unclear++)) ;;
                    3) ((failed++)) ;;
                    4) break ;;
                esac
            done
            STATS[covers_made]=$made
            STATS[covers_backs]=$backs
            [[ "$DRY_RUN" == true ]] || STATS[covers_missing]=$(( ${#missing[@]} - made ))
            (( ${#backless[@]} > 0 )) && extra=", $(plural "$backs" "back cover") $([[ "$DRY_RUN" == true ]] && echo "would be added" || echo added)"
            (( unclear > 0 )) && extra+=", $unclear unclear"
            echo ""
            (( nosrc > 0 )) && extra=", $nosrc with nothing to make one from$extra"
            (( failed > 0 )) && extra+=", $failed failed"
            echo -e "${COLOR_BOLD}$(plural "$made" cover) $([[ "$DRY_RUN" == true ]] && echo "would be created" || echo created)$extra.${COLOR_RESET}"
            echo ""
        fi
    fi

    local left=${STATS[covers_missing]} skip_note=""
    (( skipped > 0 )) && skip_note=" ($(plural "$skipped" folder) skipped)"
    echo -e "${COLOR_BOLD}Checked $(plural "$checked" folder): $(( checked - left )) with a cover, $left missing$skip_note${COLOR_RESET}"
    return 0
}

# Module loaded successfully
return 0
