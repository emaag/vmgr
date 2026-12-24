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
    local f lower source="" kind=""

    # An image with the cover's name but another extension
    for f in "$dir"/*; do
        [[ -f "$f" ]] || continue
        lower="${f##*/}"; lower="${lower,,}"
        case "$lower" in
            "${base,,}.png"|"${base,,}.jpeg"|"${base,,}.webp"|"${base,,}.bmp")
                source="$f"; kind="converted from ${f##*/}"; break ;;
        esac
    done
    # Otherwise the first video in the folder
    if [[ -z "$source" ]]; then
        for f in "$dir"/*; do
            [[ -f "$f" && "${f##*/}" != .* ]] || continue
            if is_video_file "$f"; then source="$f"; kind="frame at ${COVER_FRAME_PERCENT}% of ${f##*/}"; break; fi
        done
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
            if [[ -f "$thumb" ]]; then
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
# ffmpeg write an empty file without any error.
_cover_encode() {
    local src="$1" out="$2" ss="${3:-}" msg
    local -a seek=() vf=()
    [[ -n "$ss" ]] && seek=(-ss "$ss")
    (( ${COVER_WIDTH:-0} > 0 )) && vf=(-vf "scale=min(${COVER_WIDTH}\\,iw):-2")
    msg=$(ffmpeg -v error -y "${seek[@]}" -i "$src" -frames:v 1 "${vf[@]}" -q:v "${COVER_QUALITY:-3}" "$out" 2>&1 </dev/null)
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

# Turn a folder name into search words: no [tags], (year) or quality markers
_cover_query() {
    local word out=""
    local -a words=()
    read -ra words <<< "$(printf '%s' "$1" | sed -E 's/\[[^]]*\]/ /g; s/\([^)]*\)/ /g; s/[._]+/ /g')"
    for word in "${words[@]}"; do
        case "${word,,}" in
            360p|480p|540p|720p|1080p|2160p|4k|uhd|web-dl|webrip|bdrip|dvdrip|x264|x265|h264|h265|hevc|xxx) ;;
            *) out+="${out:+ }$word" ;;
        esac
    done
    printf '%s' "$out"
}

# Comparison form of a title: lower case, "&" as "and", letters and digits only
_cover_norm() {
    local t="${1,,}"
    t="${t//\&/and}"
    printf '%s' "${t//[^[:alnum:]]/}"
}

# Search movies. Args: $1 query, $2 file for the reply. Prints the HTTP status.
# The token goes to curl on stdin so it never shows in the process list.
_cover_api_search() {
    printf 'header = "Authorization: Bearer %s"\n' "$(_cover_token)" |
        curl -sS -m 30 -K - -A vmgr -H 'Accept: application/json' -G \
             --data-urlencode "q=$1" --data-urlencode "per_page=25" \
             -o "$2" -w '%{http_code}' "$COVER_TPDB_API/movies" 2>/dev/null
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

# Look one folder up by name and save its covers. Only an exact title match
# counts. With $2 = back the front already exists and only the back is saved.
# Returns: 0 saved/would save, 1 no match (a frame may be used instead),
# 2 several matches, 3 download or search error, 4 stop asking (token or limit).
_cover_fetch_one() {
    local only="${2:-}"
    local dir="$1" rel="${1#"$COVER_ROOT"/}"
    [[ "$rel" == "$1" ]] && rel="$1"
    local name="${dir##*/}" query want year="" reply code
    query="$(_cover_query "$name")"
    want="$(_cover_norm "$query")"
    [[ "$name" =~ \((19|20)[0-9][0-9]\) ]] && year="${BASH_REMATCH[0]//[()]/}"
    [[ -z "$want" ]] && return 1

    reply=$(mktemp) || return 3
    code=$(_cover_api_search "$query" "$reply")
    case "$code" in
        200) ;;
        401|403) rm -f "$reply"; log_error "ThePornDB refused the request (HTTP $code). Check the token in $(_cover_token_file)"; return 4 ;;
        429) rm -f "$reply"; log_error "ThePornDB says too many requests. Try again later."; return 4 ;;
        *) rm -f "$reply"; echo -e "  ${COLOR_RED}search failed${COLOR_RESET} (HTTP ${code:-none}): $rel"; return 3 ;;
    esac

    local rows title date front back
    if ! rows=$(jq -r '.data[] | [.title // "", .date // "", .background.full? // "", .background_back.full? // ""] | join("\u001f")' "$reply" 2>/dev/null); then
        rm -f "$reply"
        echo -e "  ${COLOR_RED}search failed${COLOR_RESET} (unreadable reply): $rel"
        return 3
    fi
    rm -f "$reply"

    local -a hits=() same_year=()
    while IFS=$'\x1f' read -r title date front back; do
        back="${back%$'\r'}"
        [[ -n "$front" && "$(_cover_norm "$title")" == "$want" ]] || continue
        hits+=("$title"$'\x1f'"$date"$'\x1f'"$front"$'\x1f'"$back")
        [[ -n "$year" && "$date" == "$year"* ]] && same_year+=("${hits[-1]}")
    done <<< "$rows"
    (( ${#same_year[@]} > 0 )) && hits=("${same_year[@]}")

    (( ${#hits[@]} == 0 )) && return 1
    if (( ${#hits[@]} > 1 )); then
        echo -e "  ${COLOR_YELLOW}${#hits[@]} titles match, skipped${COLOR_RESET} (add the year, like \"(2019)\", to the folder name): $rel"
        return 2
    fi

    IFS=$'\x1f' read -r title date front back <<< "${hits[0]}"
    local target_name="${COVER_FILENAMES%%,*}" back_name="${COVER_BACK_FILENAME:-2.jpg}"
    target_name="${target_name// /}"
    if [[ "$only" == back ]]; then
        [[ -z "$back" ]] && return 1
        if [[ "$DRY_RUN" == true ]]; then
            echo -e "  ${COLOR_YELLOW}[DRY RUN]${COLOR_RESET} Would save $back_name from \"$title\" ${date:0:4}: $rel"
        elif _cover_download "$back" "$dir/$back_name"; then
            echo -e "  ${COLOR_GREEN}saved${COLOR_RESET} $back_name from \"$title\" ${date:0:4}: $rel"
        else
            echo -e "  ${COLOR_RED}failed${COLOR_RESET} to download the back cover: $rel"
            return 3
        fi
        return 0
    fi
    local both="$target_name"
    if [[ -z "$back" ]]; then both+=" (no back cover listed)"
    elif [[ -e "$dir/$back_name" ]]; then back=""; both+=" (kept the existing $back_name)"
    else both+=" and $back_name"; fi

    if [[ "$DRY_RUN" == true ]]; then
        echo -e "  ${COLOR_YELLOW}[DRY RUN]${COLOR_RESET} Would save $both from \"$title\" ${date:0:4}: $rel"
        return 0
    fi
    if ! _cover_download "$front" "$dir/$target_name"; then
        echo -e "  ${COLOR_RED}failed${COLOR_RESET} to download the cover: $rel"
        return 3
    fi
    if [[ -n "$back" ]] && ! _cover_download "$back" "$dir/$back_name"; then
        both="$target_name (the back cover failed to download)"
    fi
    echo -e "  ${COLOR_GREEN}saved${COLOR_RESET} $both from \"$title\" ${date:0:4}: $rel"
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
        echo -e "${COLOR_BOLD}${COLOR_GREEN}Folders WITH a cover:${COLOR_RESET}"
        printf '  %s\n' "${present[@]}"
        echo ""
    fi
    if [[ ${#missing[@]} -gt 0 ]]; then
        echo -e "${COLOR_BOLD}${COLOR_YELLOW}Folders MISSING ${COVER_FILENAMES:-folder.jpg}:${COLOR_RESET}"
        printf '  %s\n' "${missing[@]}"
        echo ""
    fi

    if [[ ${#backless[@]} -gt 0 ]]; then
        echo -e "${COLOR_BOLD}${COLOR_YELLOW}Folders with a cover but no ${COVER_BACK_FILENAME:-2.jpg}:${COLOR_RESET}"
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
            local d made=0 nosrc=0 failed=0 unclear=0 asked=0 rc extra="" stop=false
            for d in "${missing[@]}"; do
                if [[ "$fetch" == true ]]; then
                    (( asked++ > 0 )) && sleep "${COVER_FETCH_DELAY:-1}"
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
                (( asked++ > 0 )) && sleep "${COVER_FETCH_DELAY:-1}"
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
            (( ${#backless[@]} > 0 )) && extra=", $backs back covers $([[ "$DRY_RUN" == true ]] && echo "would be added" || echo added)"
            (( unclear > 0 )) && extra+=", $unclear unclear"
            echo ""
            echo -e "${COLOR_BOLD}$made $([[ "$DRY_RUN" == true ]] && echo "would be created" || echo created), $nosrc with nothing to make one from, $failed failed$extra.${COLOR_RESET}"
            echo ""
        fi
    fi

    echo -e "${COLOR_BOLD}Checked $checked folders: ${#present[@]} with a cover, ${#missing[@]} missing (skipped $skipped)${COLOR_RESET}"
    return 0
}

# Module loaded successfully
return 0
