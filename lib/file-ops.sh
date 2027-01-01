#!/usr/bin/env bash
#
# Video Manager Ultimate - File Operations Module
# Part of the modular video management system
#
# This module provides file operation functions for:
# - Bracket notation application
# - Filename cleanup and renaming
# - Directory flattening
# - Bulk file renaming operations
#
# Dependencies: core.sh, logging.sh, platform.sh, utils.sh
# Status: Phase 2 - Modularization
# Version: 1.2.0
#

################################################################################
# CORE RENAMING FUNCTIONS
################################################################################

# Video sites that downloaders put in front of the real name
_SOURCE_SITES=" xvideos xnxx pornhub xhamster redtube youporn spankbang eporner "

# "studio_some_long_title" -> "studio some_long_title": a name written with
# underscores instead of spaces, so only its first word becomes the tag. Also
# undoes "[studio_some_long_title]". With tidy on, a leading video site goes too.
# Names with spaces, or fewer than two underscores, are unchanged.
_split_underscore_name() {
    local name="$1" first
    [[ "$name" =~ ^\[([[:alnum:]_]+)\]$ ]] && name="${BASH_REMATCH[1]}"
    if [[ "$name" == *[[:space:]]* || ! "$name" =~ ^[[:alpha:]][[:alnum:]]*_+[[:alnum:]]+_+[[:alnum:]] ]]; then
        echo "$1"
        return
    fi
    first="${name%%_*}"
    if [[ "${TIDY_NAMES:-false}" == true && "$_SOURCE_SITES" == *" ${first,,} "* ]]; then
        name="${name#"$first"}"; name="${name#"${name%%[!_]*}"}"
        first="${name%%_*}"
    fi
    name="${name#"$first"}"; name="${name#"${name%%[!_]*}"}"
    echo "$first${name:+ $name}"
}

# Apply bracket notation to filename
apply_bracket_notation() {
    local filename="$1"

    # Validate input
    if [[ -z "$filename" ]]; then
        log_error "apply_bracket_notation: filename parameter is required"
        return 1
    fi

    # Separate name and extension
    local name="${filename%.*}"
    local ext="${filename##*.}"
    [[ "$ext" == "$filename" ]] && ext="" || ext=".$ext"

    # Leading whitespace would hide the first word
    name="${name#"${name%%[![:space:]]*}"}"
    # ...and trailing whitespace would end up as a space before the extension
    name="${name%"${name##*[![:space:]]}"}"

    name=$(_split_underscore_name "$name")

    # Match and extract first word and the rest (letters in any script count)
    if [[ "$name" =~ ^([[:alnum:]_]+)[.\ \-]?(.*)$ ]]; then
        local first_word="${BASH_REMATCH[1]}"
        local rest="${BASH_REMATCH[2]}"

        # Capitalize first letter
        first_word="${first_word^}"

        # Construct new filename
        local new_name="[$first_word]"
        [[ -n "$rest" ]] && new_name+=" $rest"
        new_name+="$ext"

        echo "$new_name"
    else
        echo "$name$ext"
    fi
}

# Remove dash patterns
remove_dashes() {
    local filename="$1"
    echo "${filename// - / }"
}

# Fix spacing after brackets
fix_bracket_spacing() {
    local filename="$1"
    # The space goes between ] and the name, never between ] and the extension
    echo "$filename" | sed -E 's/\]([^[:space:]])/] \1/g; s/\] (\.[^. ]+)$/]\1/'
}

# Full cleanup pipeline
cleanup_filename() {
    local filename="$1"

    log_verbose "  Processing: $filename"

    # Step 1: Remove dashes
    filename=$(remove_dashes "$filename")
    log_verbose "    After dash removal: $filename"

    # Step 2: Apply bracket notation
    filename=$(apply_bracket_notation "$filename")
    log_verbose "    After bracket notation: $filename"

    # Step 3: Fix spacing
    filename=$(fix_bracket_spacing "$filename")
    log_verbose "    After spacing fix: $filename"

    echo "$filename"
}

################################################################################
# NAMING PATTERNS (selected with --pattern; default: bracket)
################################################################################

RENAME_PATTERNS="bracket title-case snake_case strip-junk"

# Split "name.ext" into the globals _FN_NAME and _FN_EXT (ext includes the dot).
# A leading dot (hidden file) is not an extension.
_split_filename() {
    local filename="$1"
    _FN_NAME="${filename%.*}"
    _FN_EXT="${filename##*.}"
    if [[ "$_FN_EXT" == "$filename" || -z "$_FN_NAME" ]]; then
        _FN_NAME="$filename"
        _FN_EXT=""
    else
        _FN_EXT=".$_FN_EXT"
    fi
}

# "my_show.s01e01" -> "My Show S01e01"
title_case_filename() {
    _split_filename "$1"
    local name="${_FN_NAME//[._]/ }" out="" word
    name="${name,,}"
    for word in $name; do
        out+="${out:+ }${word^}"
    done
    echo "${out:-$_FN_NAME}$_FN_EXT"
}

# "My Show - S01E01" -> "my_show_s01e01"
snake_case_filename() {
    _split_filename "$1"
    local name="${_FN_NAME,,}"
    name=$(printf '%s' "$name" | sed -E 's/[^[:alnum:]]+/_/g; s/^_+//; s/_+$//')
    echo "${name:-$_FN_NAME}$_FN_EXT"
}

# Words that only describe how a release was encoded; matched case-insensitively
_JUNK_WORDS=" 2160p 1440p 1080p 1080i 720p 576p 480p 4k uhd hd fhd x264 x265 h264 h265 hevc avc xvid divx webrip web-dl webdl web bluray blu-ray brrip bdrip hdrip dvdrip hdtv aac aac2.0 ac3 eac3 dts dd5.1 ddp5.1 5.1 7.1 10bit 8bit hdr hdr10 sdr proper repack internal "

# "Show.Name.1080p.WEB-DL.x264.mkv" -> "Show Name.mkv"
strip_junk_filename() {
    _split_filename "$1"
    local name="${_FN_NAME//_/ }" out="" word bare
    # dots separate words, except inside numbers like 5.1
    name=$(printf '%s' "$name" | sed -E 's/([^0-9])\./\1 /g; s/\.([^0-9])/ \1/g')
    for word in $name; do
        bare="${word#[[(]}"; bare="${bare%[])]}"
        bare="${bare,,}"
        [[ "$_JUNK_WORDS" == *" $bare "* ]] && continue
        out+="${out:+ }$word"
    done
    echo "${out:-$_FN_NAME}$_FN_EXT"
}

# Date formats --date-format accepts; the first is the default.
DATE_FORMATS="dd.mm.yyyy yy.mm.dd yyyy-mm-dd"

# Write day $1, month $2, four-digit year $3 in the chosen DATE_FORMAT.
_emit_date() {
    case "${DATE_FORMAT:-dd.mm.yyyy}" in
        yy.mm.dd)   echo "${3:2:2}.$2.$1" ;;
        yyyy-mm-dd) echo "$3-$2-$1" ;;
        *)          echo "$1.$2.$3" ;;
    esac
}

# Rewrite every date matched by regex $1 inside string $3 in DATE_FORMAT.
# The regex captures lead (1), three number groups (2-4) and trail (5).
# $2 says what the groups are: ymd, dmy (a mm.dd.yyyy date is recognised by
# a month over 12), or yymmdd (two-digit year, read as 20yy). Impossible
# dates (month 13, day 32, ...) are left as they were.
_reformat_dates() {
    local re="$1" order="$2" s="$3" out="" whole lead trail before d mo y a b c tmp
    while [[ "$s" =~ $re ]]; do
        whole="${BASH_REMATCH[0]}"; lead="${BASH_REMATCH[1]}"; trail="${BASH_REMATCH[5]}"
        a="${BASH_REMATCH[2]}"; b="${BASH_REMATCH[3]}"; c="${BASH_REMATCH[4]}"
        case "$order" in
            ymd)    y="$a"; mo="$b"; d="$c" ;;
            yymmdd) y="20$a"; mo="$b"; d="$c" ;;
            *)      d="$a"; mo="$b"; y="$c"
                    if (( 10#$mo > 12 && 10#$d <= 12 )); then tmp="$d"; d="$mo"; mo="$tmp"; fi ;;
        esac
        before="${s%%"$whole"*}"
        s="${s#*"$whole"}"
        if (( 10#$mo >= 1 && 10#$mo <= 12 && 10#$d >= 1 && 10#$d <= 31 && 10#$y >= 1900 && 10#$y <= 2099 )); then
            out+="$before$lead$(_emit_date "$d" "$mo" "$y")"
            s="$trail$s"
        else
            out+="$before$whole"
        fi
    done
    echo "$out$s"
}

# Write dates in the name in DATE_FORMAT (default dd.mm.yyyy). Understands
# yyyy-mm-dd, yyyymmdd, dd-mm-yyyy, mm-dd-yyyy (when the month is over 12) and
# yy-mm-dd with two-digit years 00-39; separators are - . _ or a space. A date
# with the day first is read day first, so 03-04-2024 is 3 April.
normalize_dates_filename() {
    _split_filename "$1"
    local name="$_FN_NAME" ext="$_FN_EXT" sep='[-._ ]'
    name=$(_reformat_dates "(^|[^0-9])([0-9]{4})$sep([0-9]{2})$sep([0-9]{2})([^0-9]|\$)" ymd "$name")
    name=$(_reformat_dates '(^|[^0-9])([0-9]{4})([0-9]{2})([0-9]{2})([^0-9]|$)' ymd "$name")
    name=$(_reformat_dates "(^|[^0-9])([0-9]{2})$sep([0-9]{2})$sep([0-9]{4})([^0-9]|\$)" dmy "$name")
    name=$(_reformat_dates "(^|[^0-9])([0-3][0-9])$sep([0-9]{2})$sep([0-9]{2})([^0-9]|\$)" yymmdd "$name")
    [[ "${DATE_FIRST:-false}" == true ]] && name=$(_move_date_first "$name")
    echo "$name$ext"
}

# "[Studio] Title (26.10.31)" -> "[Studio] 26.10.31 Title": move the first date
# (already in DATE_FORMAT) to just after a leading [tag], dropping the
# parentheses around it. Names with no leading tag or no date are unchanged.
_move_date_first() {
    local name="$1" dre tag rest before after date
    case "${DATE_FORMAT:-dd.mm.yyyy}" in
        yy.mm.dd)   dre='[0-9]{2}\.[0-9]{2}\.[0-9]{2}' ;;
        yyyy-mm-dd) dre='[0-9]{4}-[0-9]{2}-[0-9]{2}' ;;
        *)          dre='[0-9]{2}\.[0-9]{2}\.[0-9]{4}' ;;
    esac
    [[ "$name" =~ ^(\[[^]]*\])[[:space:]]*(.*)$ ]] || { echo "$name"; return; }
    tag="${BASH_REMATCH[1]}"; rest="${BASH_REMATCH[2]}"
    [[ "$rest" =~ ^$dre([^0-9]|$) ]] && { echo "$name"; return; }
    [[ "$rest" =~ (^|[^0-9])($dre)([^0-9]|$) ]] || { echo "$name"; return; }
    date="${BASH_REMATCH[2]}"
    before="${rest%%"$date"*}"
    after="${rest#*"$date"}"
    if [[ "$before" == *"(" && "$after" == ")"* ]]; then
        before="${before%(}"; after="${after#)}"
    fi
    [[ "$after" == [_.]* ]] && before="${before%"${before##*[! ]}"}"
    rest="$before$after"
    rest=$(printf '%s' "$rest" | sed -E 's/  +/ /g; s/^ //; s/ +$//')
    echo "$tag $date${rest:+ $rest}"
}

# ── tidy (--tidy): studio aliases, slug names, junk words, stray characters ──

# Built-in studio spellings, "lowercase tag text=Canonical". Extend or override
# in ${STUDIO_ALIASES_FILE:-~/.config/vmgr/studios.conf} (same format, # comments).
_STUDIO_DEFAULTS="5kporn=5KPorn
adultauditions=AdultAuditions
alsscan=ALSScan
alsscan.com=ALSScan
atkgirlfriends=ATKGirlfriends
atkexotics=ATKExotics
atkhairy=ATKHairy
bangbus=BangBus
bangbros=BangBros
bangbrosclips=BangBrosClips
analmom=AnalMom
onlytarts=OnlyTarts
brattysis=BrattySis
mylfofthemonth=MylfOfTheMonth
mylfofthemonth.com=MylfOfTheMonth
glowingdesire=GlowingDesire
clubsweethearts=ClubSweethearts
herlimit=HerLimit
evilangel=EvilAngel
exxxtrasmall=ExxxtraSmall
argentinacasting=ArgentinaCasting
backroomcastingcouch=BackroomCastingCouch
badteenspunished=BadTeensPunished
adulttime=AdultTime
muchasexo=MuchaSexo"

declare -gA _STUDIO_ALIAS=()

# Fill _STUDIO_ALIAS from the built-ins and the user's file. Call in the parent
# shell (not inside $(...)) so the table is visible to later calls.
load_studio_aliases() {
    _STUDIO_ALIAS=()
    local file="${STUDIO_ALIASES_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/vmgr/studios.conf}" line key val
    while IFS= read -r line; do
        [[ -z "$line" || "$line" == \#* || "$line" != *=* ]] && continue
        key="${line%%=*}"; val="${line#*=}"
        key="${key,,}"; key="${key//[[:space:]]/}"
        val="${val#"${val%%[![:space:]]*}"}"; val="${val%"${val##*[![:space:]]}"}"
        [[ -n "$key" && -n "$val" ]] && _STUDIO_ALIAS["$key"]="$val"
    done <<< "$_STUDIO_DEFAULTS"$'\n'"$( [[ -r "$file" ]] && cat "$file" )"
}

# [bangbus] / [Bangbus] -> [BangBus]; unknown studios keep their spelling
canonical_studio_tag() {
    local text="${1#[}"; text="${text%]}"
    local canon="${_STUDIO_ALIAS[${text,,}]:-}"
    echo "[${canon:-$text}]"
}

_DATE_ANY='[0-9]{2}\.[0-9]{2}\.[0-9]{2}|[0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9]{2}\.[0-9]{2}\.[0-9]{4}'
_TIDY_EXTRA_JUNK=" xxx prt rq xfans 540p 360p 240p "
# Words in square brackets at the end that say something about the video
_TIDY_KEEP_TAGS=" bts uncut uncensored extended remastered bonus vr pov "

# Drop what releases add at the end of a name: "SD", "MP4", "MP4 GROUP",
# "720p-Group", "[Group]". Only the end is looked at, and a number or a word
# from _TIDY_KEEP_TAGS in brackets stays, as does a year in parentheses.
_trim_name_ending() {
    local name="$1" last low before
    while [[ "$name" == *" "* ]]; do
        last="${name##* }"; low="${last,,}"; before="${name% *}"
        if [[ "$low" =~ ^(sd|hq|mp4|mkv|wmv|avi)$ ]]; then :
        elif [[ "$low" =~ ^([0-9]{3,4}p|[xh]26[45]|hevc|web-dl|webrip)-[a-z0-9]+$ ]]; then :
        elif [[ "${before,,}" =~ \ (mp4|mkv|wmv|avi)$ && "$last" =~ ^[[:upper:][:digit:]]{3,}$ ]]; then :
        elif [[ "$low" =~ ^\[([a-z0-9._-]*[a-z][a-z0-9._-]*)\]$ && ! "$low" =~ ^\[(part|vol|cd|disc|scene)[._-]?[0-9]+\]$ \
                && "$_TIDY_KEEP_TAGS" != *" ${low:1:${#low}-2} "* ]]; then :
        else
            break
        fi
        name="$before"
    done
    echo "$name"
}

# Tidy what follows the studio tag:
#  - canonical studio spelling (see load_studio_aliases)
#  - en/em dashes and a leading dash are dropped
#  - dotted or dashed slugs become words: "25.12.19.katerina.karson.480p"
#    -> "25.12.19 Katerina Karson" (a leading date is kept as is)
#  - encoding/release junk words and trailing hash ids are removed
#  - a repeated name with a code is collapsed: "Morena 4023 Morena, 18" -> "Morena, 18"
# Run after --dates so dates are already in the chosen format.
tidy_filename() {
    _split_filename "$1"
    local name="${_FN_NAME//[–—]/ }" ext="$_FN_EXT" tag="" rest word bare out="" date="" slug=false
    if [[ "$name" =~ ^(\[[^]]*\])[[:space:]]*(.*)$ ]]; then
        tag=$(canonical_studio_tag "${BASH_REMATCH[1]}"); rest="${BASH_REMATCH[2]}"
    else
        rest="$name"
    fi
    rest=$(printf '%s' "$rest" | sed -E 's/^[ -]+//')

    # a leading date is set aside so its dots survive
    if [[ "$rest" =~ ^($_DATE_ANY)([^0-9]|$)(.*)$ ]]; then
        date="${BASH_REMATCH[1]}"
        rest="${BASH_REMATCH[2]}${BASH_REMATCH[3]}"
        rest=$(printf '%s' "$rest" | sed -E 's/^[._ -]+//')
    fi

    # a name with no spaces and several separators is a slug
    # (two separators, or one dot/underscore between letters: "Diosa.Xaxa")
    if [[ "$rest" != *" "* && ( "$rest" =~ [._-].*[._-] || "$rest" =~ [[:alpha:]][._][[:alpha:]] ) ]]; then
        slug=true
        rest=$(printf '%s' "$rest" | sed -E 's/([^0-9])[._-]/\1 /g; s/[._-]([^0-9])/ \1/g; s/([0-9])[._-]([0-9]{3,4}p)/\1 \2/g')
    fi
    rest="${rest//_/ }"
    rest=$(printf '%s' "$rest" | sed -E "s/([^ ])([[(])/\\1 \\2/g; s/([[:alpha:]])-'/\\1'/g")

    # read, not an unquoted $rest: "[tk]" would match a file named "t"
    local -a words=()
    read -ra words <<< "$rest"
    for word in ${words[@]+"${words[@]}"}; do
        bare="${word#[[(]}"; bare="${bare%[])]}"; bare="${bare,,}"
        [[ "$_JUNK_WORDS$_TIDY_EXTRA_JUNK" == *" $bare "* ]] && continue
        [[ "$bare" =~ ^[0-9a-f]{8}$ && "$bare" =~ [0-9] && "$bare" =~ [a-f] ]] && continue
        [[ "$slug" == true && "$word" == "${word,,}" ]] && word="${word^}"
        out+="${out:+ }$word"
    done
    out=$(_trim_name_ending "$out")
    # a repeated leading name around a number is dropped ("Ann 123 Ann" -> "Ann")
    # done in bash: macOS sed has no back-references in extended patterns
    rest="$out"
    if [[ "$out" =~ ^([[:alpha:]]+)\ [0-9]{3,4}\ (.*)$ ]]; then
        word="${BASH_REMATCH[1]}"; bare="${BASH_REMATCH[2]}"
        [[ "$bare" == "$word" || "$bare" == "$word"[^[:alnum:]_]* ]] && rest="$bare"
    fi

    out="$tag"
    [[ -n "$date" ]] && out+="${out:+ }$date"
    [[ -n "$rest" ]] && out+="${out:+ }$rest"
    echo "${out:-$_FN_NAME}$ext"
}

# The pattern's transform, then the optional passes: dates, then tidy
_pattern_then_extras() {
    local n
    n=$("$_RENAME_BASE_FN" "$1")
    [[ "${NORMALIZE_DATES:-false}" == true ]] && n=$(normalize_dates_filename "$n")
    [[ "${TIDY_NAMES:-false}" == true ]] && n=$(tidy_filename "$n")
    echo "$n"
}

# What a file name becomes under the current rename options (for the menu's
# example line). Prints the name unchanged for an unknown pattern.
rename_preview_name() {
    local fn
    fn=$(rename_transform_for_pattern "${RENAME_PATTERN:-bracket}") || { echo "$1"; return; }
    [[ "${TIDY_NAMES:-false}" == true ]] && load_studio_aliases
    _RENAME_BASE_FN="$fn"
    _pattern_then_extras "$1"
}

# Short description of the current rename options, e.g. "bracket, yy.mm.dd, date first, tidy"
rename_options_summary() {
    local out="${RENAME_PATTERN:-bracket}"
    [[ "${NORMALIZE_DATES:-false}" == true ]] && out+=", ${DATE_FORMAT:-dd.mm.yyyy}"
    [[ "${DATE_FIRST:-false}" == true ]] && out+=", date first"
    [[ "${TIDY_NAMES:-false}" == true ]] && out+=", tidy"
    echo "$out"
}

# Name of the transform function for a pattern; non-zero for unknown patterns
rename_transform_for_pattern() {
    case "$1" in
        bracket)     echo "cleanup_filename" ;;
        title-case)  echo "title_case_filename" ;;
        snake_case)  echo "snake_case_filename" ;;
        strip-junk)  echo "strip_junk_filename" ;;
        *) return 1 ;;
    esac
}

################################################################################
# BULK RENAME OPERATIONS
################################################################################

# Subtitle files directly in a folder, listed once so a rename of many videos
# does not read the folder again for each one
declare -ga _SUBTITLE_NAMES=()
_load_subtitle_names() {
    local f
    _SUBTITLE_NAMES=()
    while IFS= read -r -d '' f; do
        _SUBTITLE_NAMES+=("${f##*/}")
    done < <(find "$1" -maxdepth 1 -type f \( -iname "*.srt" -o -iname "*.vtt" -o -iname "*.ass" \
        -o -iname "*.ssa" -o -iname "*.sub" -o -iname "*.idx" \) -print0 2>/dev/null)
}

# Bring a renamed or moved video's subtitles along: "old.srt", "old.en.srt" and
# "old_EN.vtt" follow "old.mp4". Never overwrites. Run _load_subtitle_names on the
# video's old folder first.
# Args: $1 - old video path, $2 - new video path, $3 - dry run
# Adds to _SUBTITLES_MOVED.
_SUBTITLES_MOVED=0
_move_subtitles_of() {
    local dir="${1%/*}" to="${2%/*}" old="${1##*/}" new="${2##*/}" dry_run="${3:-false}" name rest ext owner
    old="${old%.*}"; new="${new%.*}"
    local language='^(\.[[:alpha:]]{2,}(-[[:alnum:]]{2,4})?|[_-][[:alpha:]]{2})*\.[[:alnum:]]+$'
    [[ "$dir/$old" != "$to/$new" ]] || return 0
    for name in ${_SUBTITLE_NAMES[@]+"${_SUBTITLE_NAMES[@]}"}; do
        [[ "$name" == "$old"* ]] || continue
        rest="${name#"$old"}"
        [[ "$rest" =~ $language && -f "$dir/$name" ]] || continue
        # "Show.extra.en.srt" belongs to "Show.extra.mp4" when there is one
        owner="${name%.*}"
        while (( ${#owner} > ${#old} )); do
            for ext in mp4 mkv avi mov wmv flv webm m4v mpg mpeg 3gp; do
                [[ -e "$dir/$owner.$ext" ]] && continue 3
            done
            owner="${owner%[._-]*}"
        done
        if [[ -e "$to/$new$rest" && ! "$to/$new$rest" -ef "$dir/$name" ]]; then
            log_warning "Subtitles left where they are, the name is taken: $new$rest"
            continue
        fi
        if [[ "$dry_run" == true ]]; then
            log_message "DRYRUN" "Would move: $dir/$name -> $to/$new$rest"
        elif move_exact "$dir/$name" "$to/$new$rest" 2>/dev/null; then
            undo_record "$dir/$name" "$to/$new$rest"
            log_message "MOVE" "Success: $dir/$name -> $to/$new$rest"
        else
            log_error "Failed to move: $dir/$name"
            continue
        fi
        echo "    + $new$rest"
        _SUBTITLES_MOVED=$((_SUBTITLES_MOVED + 1))
    done
    return 0
}

# Shared engine: apply transform_fn to every video file in directory
_apply_transform_to_directory() {
    local directory="$1"
    local dry_run="${2:-false}"
    local transform_fn="$3"

    log_info "Scanning directory: $directory"

    local file_count=0
    local renamed_count=0

    local total_files
    total_files=$(find "$directory" -maxdepth 1 -type f \( \
        -iname "*.mp4" -o -iname "*.mkv" -o -iname "*.avi" -o -iname "*.mov" -o \
        -iname "*.wmv" -o -iname "*.flv" -o -iname "*.webm" -o -iname "*.m4v" -o \
        -iname "*.mpg" -o -iname "*.mpeg" -o -iname "*.3gp" \
        \) 2>/dev/null | wc -l)
    log_info "Found $total_files video files to process"

    if [[ "$total_files" -eq 0 ]]; then
        log_info "Nothing to do"
        return 0
    fi

    echo ""
    _load_subtitle_names "$directory"
    _SUBTITLES_MOVED=0

    while IFS= read -r -d '' file; do
        [[ "${file##*/}" == .* ]] && continue

        if ! is_video_file "$file"; then
            continue
        fi

        ((file_count++))
        ((STATS[files_processed]++))

        local filename
        filename="${file##*/}"
        local new_filename
        new_filename=$("$transform_fn" "$filename")

        if [[ "$(type -t ui_progress)" == "function" ]]; then
            ui_progress "$file_count" "$total_files" "Processing"
        else
            echo -ne "\r${COLOR_CYAN}Processing: [$file_count/$total_files] ${COLOR_RESET}"
        fi

        if [[ "$filename" != "$new_filename" ]]; then
            local new_path="$directory/$new_filename"

            if [[ -e "$new_path" && "$new_path" != "$file" && ! "$new_path" -ef "$file" ]]; then
                new_filename=$(get_safe_filename "$directory" "$new_filename")
                new_path="$directory/$new_filename"
            fi

            echo -ne "\r\033[K"

            if [[ "$dry_run" == true ]]; then
                if [[ "$(type -t ui_change)" == "function" ]]; then
                    ui_change "$filename" "$new_filename" true
                else
                    echo -e "${COLOR_YELLOW}[DRY RUN]${COLOR_RESET} Would rename:"
                    echo -e "  ${COLOR_WHITE}From:${COLOR_RESET} $filename"
                    echo -e "  ${COLOR_WHITE}To:${COLOR_RESET}   $new_filename"
                fi
                ((STATS[files_previewed]++))
                log_message "DRYRUN" "Would rename: $filename -> $new_filename"
                _move_subtitles_of "$file" "$new_path" true
            else
                if [[ -e "$new_path" && "$new_path" -ef "$file" ]]; then
                    # case-only rename on a case-insensitive filesystem: go via a temp name
                    mv -- "$file" "$file.vmgr-tmp.$$" 2>/dev/null && mv -- "$file.vmgr-tmp.$$" "$new_path" 2>/dev/null
                else
                    mv -- "$file" "$new_path" 2>/dev/null
                fi
                if [[ $? -eq 0 ]]; then
                    if [[ "$(type -t ui_change)" == "function" ]]; then
                        ui_change "$filename" "$new_filename"
                    else
                        echo -e "${COLOR_GREEN}${SYMBOL_ARROW}${COLOR_RESET} Renamed:"
                        echo -e "  ${COLOR_WHITE}From:${COLOR_RESET} $filename"
                        echo -e "  ${COLOR_WHITE}To:${COLOR_RESET}   $new_filename"
                    fi
                    undo_record "$file" "$new_path"
                    log_message "RENAME" "Success: $filename -> $new_filename"
                    _move_subtitles_of "$file" "$new_path"
                    ((renamed_count++))
                    ((STATS[files_renamed]++))
                else
                    log_error "Failed to rename: $filename"
                fi
            fi
        else
            ((STATS[files_skipped]++))
            log_verbose "Skipped (no change needed): $filename"
        fi
    done < <(find "$directory" -maxdepth 1 -type f -print0)

    echo -ne "\r\033[K"

    if [[ "$dry_run" == true ]]; then
        log_info "Dry run complete - no files were actually renamed"
    else
        log_success "Renamed $renamed_count out of $file_count video files"
        if (( _SUBTITLES_MOVED > 0 )); then log_info "Subtitle files renamed with them: $_SUBTITLES_MOVED"; fi
    fi
}

rename_files_in_directory() {
    local transform_fn
    if ! transform_fn=$(rename_transform_for_pattern "${RENAME_PATTERN:-bracket}"); then
        log_error "Unknown rename pattern: $RENAME_PATTERN (choose from: $RENAME_PATTERNS)"
        return 1
    fi
    if [[ "${NORMALIZE_DATES:-false}" == true || "${TIDY_NAMES:-false}" == true ]]; then
        _RENAME_BASE_FN="$transform_fn"
        transform_fn="_pattern_then_extras"
        [[ "${TIDY_NAMES:-false}" == true ]] && load_studio_aliases
    fi
    _apply_transform_to_directory "$1" "$2" "$transform_fn"
}
remove_dashes_in_directory()       { _apply_transform_to_directory "$1" "$2" "remove_dashes"; }
fix_bracket_spacing_in_directory() { _apply_transform_to_directory "$1" "$2" "fix_bracket_spacing"; }

################################################################################
# DIRECTORY FLATTENING
################################################################################

flatten_directory() {
    local top_dir="$1"
    local dry_run="${2:-false}"

    log_info "Flattening directory structure: $top_dir"
    log_verbose "Moving all video files from subdirectories to: $top_dir"

    local moved_count=0
    local conflict_count=0
    local sub_dir=""
    _SUBTITLES_MOVED=0

    # Find all video files NOT in the top directory
    while IFS= read -r file; do
        ((STATS[files_processed]++))

        local base_name="${file##*/}"
        local target="$top_dir/$base_name"

        log_verbose "Found: $file"

        # Check for conflicts
        if [[ -e "$target" ]]; then
            local file_size=$(get_file_size "$file")
            local target_size=$(get_file_size "$target")

            if [[ "$file_size" == "$target_size" ]]; then
                log_warning "Possible duplicate (same size): $base_name"
                log_verbose "  Source: $file ($file_size bytes)"
                log_verbose "  Target: $target ($target_size bytes)"
                ((STATS[files_skipped]++))
                continue
            fi

            base_name=$(get_safe_filename "$top_dir" "$base_name")
            target="$top_dir/$base_name"
            ((conflict_count++))
        fi

        if [[ "${file%/*}" != "$sub_dir" ]]; then
            sub_dir="${file%/*}"
            _load_subtitle_names "$sub_dir"
        fi

        if [[ "$dry_run" == true ]]; then
            echo -e "${COLOR_YELLOW}[DRY RUN]${COLOR_RESET} Would move: $file ${COLOR_ARROW} $target"
            log_message "DRYRUN" "Would move: $file -> $target"
            _move_subtitles_of "$file" "$target" true
        else
            mv "$file" "$target" 2>/dev/null
            if [[ $? -eq 0 ]]; then
                echo -e "${COLOR_GREEN}${SYMBOL_ARROW}${COLOR_RESET} Moved: $(basename "$file") ${COLOR_CYAN}${SYMBOL_ARROW}${COLOR_RESET} $target"
                undo_record "$file" "$target"
                log_message "MOVE" "Success: $file -> $target"
                _move_subtitles_of "$file" "$target"
                ((moved_count++))
                ((STATS[files_moved]++))
            else
                log_error "Failed to move: $file"
            fi
        fi
    done < <(find "$top_dir" -mindepth 2 -type f ! -path '*/.vmgr-trash/*' | grep -iE '\.(mp4|mkv|avi|mov|wmv|flv|webm|m4v|mpg|mpeg|3gp)$')

    if [[ "$dry_run" == true ]]; then
        log_info "Dry run complete - no files were actually moved"
    else
        log_success "Moved $moved_count video files to top directory"
        if (( _SUBTITLES_MOVED > 0 )); then log_info "Subtitle files moved with them: $_SUBTITLES_MOVED"; fi
        if [[ $conflict_count -gt 0 ]]; then
            log_warning "Resolved $conflict_count filename conflicts"
        fi
    fi
}

################################################################################
# IMAGE FORMAT CONVERSION
################################################################################

# Global setting for recursive image operations
IMAGE_RECURSIVE=${IMAGE_RECURSIVE:-false}

# Check if ImageMagick is available
check_imagemagick() {
    if ! command -v convert &>/dev/null; then
        log_error "ImageMagick is required for this operation"
        log_info "Install with: sudo apt install imagemagick"
        return 1
    fi
    return 0
}

# Generic image conversion function
# Usage: convert_images_to_jpg <directory> <extension> <dry_run> <recursive>
# For rename-only (jpeg->jpg), use rename mode
convert_images_to_jpg() {
    local directory="$1"
    local source_ext="$2"
    local dry_run="${3:-false}"
    local recursive="${4:-false}"
    local rename_only="${5:-false}"

    local ext_upper="${source_ext^^}"
    log_info "Converting $ext_upper to JPG in: $directory"
    [[ "$recursive" == true ]] && log_info "Recursive mode: ON"

    # Check for ImageMagick if actual conversion needed
    if [[ "$rename_only" != true ]]; then
        check_imagemagick || return 1
    fi

    local file_count=0
    local converted_count=0
    local error_count=0
    local stamp
    stamp="$(date +%Y%m%d-%H%M%S)"

    # Build find command based on recursive setting
    local depth_args=""
    [[ "$recursive" != true ]] && depth_args="-maxdepth 1"

    # Count total files first
    local total_files=$(find "$directory" $depth_args -type f ! -path '*/.vmgr-trash/*' -iname "*.$source_ext" 2>/dev/null | wc -l)
    log_info "Found $total_files .$source_ext files to convert"

    if [[ $total_files -eq 0 ]]; then
        log_info "No .$source_ext files found"
        return 0
    fi

    echo ""

    local online=0 online_bytes=0
    while IFS= read -r -d '' file; do
        [[ "${file##*/}" == .* ]] && continue
        # converting reads the picture; renaming does not
        if [[ "$rename_only" != true ]] && is_online_only "$file"; then
            online=$(( online + 1 )); online_bytes=$(( online_bytes + $(get_file_size "$file") ))
            continue
        fi

        ((file_count++))
        ((STATS[files_processed]++))

        local filename="${file##*/}"
        local filedir="${file%/*}"
        local basename="${filename%.*}"
        local new_filename="${basename}.jpg"
        local new_path="$filedir/$new_filename"

        # Progress indicator
        if [[ "$(type -t ui_progress)" == "function" ]]; then
            ui_progress "$file_count" "$total_files" "Processing"
        else
            echo -ne "\r${COLOR_CYAN}Processing: [$file_count/$total_files] ${COLOR_RESET}"
        fi

        # Check for conflicts
        if [[ -e "$new_path" && "$new_path" != "$file" && ! "$new_path" -ef "$file" ]]; then
            new_filename=$(get_safe_filename "$filedir" "$new_filename")
            new_path="$filedir/$new_filename"
        fi

        echo -ne "\r\033[K" # Clear line

        if [[ "$dry_run" == true ]]; then
            echo -e "${COLOR_YELLOW}[DRY RUN]${COLOR_RESET} Would convert:"
            echo -e "  ${COLOR_WHITE}From:${COLOR_RESET} $filename"
            echo -e "  ${COLOR_WHITE}To:${COLOR_RESET}   $new_filename"
            [[ "$recursive" == true && "$filedir" != "$directory" ]] && \
                echo -e "  ${COLOR_CYAN}In:${COLOR_RESET}   ${filedir#$directory/}"
            log_message "DRYRUN" "Would convert: $file -> $new_path"
        else
            local success=false
            if [[ "$rename_only" == true ]]; then
                # Just rename (for jpeg->jpg)
                if mv -- "$file" "$new_path" 2>/dev/null; then
                    success=true
                    undo_record "$file" "$new_path"
                fi
            else
                # Actual conversion using ImageMagick. The original goes to the trash
                # (not deleted), and the undo log also lists the new .jpg so an undo
                # puts the original back and moves the .jpg out of the way.
                if convert "$file" -quality 90 "$new_path" 2>/dev/null; then
                    if trash_file "$file" "$directory" "$stamp"; then
                        success=true
                        local jrel="${new_path#"$directory"/}" jdest jn=1
                        jdest="$directory/$VMGR_TRASH_DIR/$stamp/$jrel"
                        while [[ -e "$jdest" ]]; do jdest="$directory/$VMGR_TRASH_DIR/$stamp/$jrel.$((++jn))"; done
                        undo_record "$jdest" "$new_path"
                    else
                        log_warning "Could not move the original to the trash, leaving it in place: $filename"
                        rm -f "$new_path"
                    fi
                fi
            fi

            if [[ "$success" == true ]]; then
                echo -e "${COLOR_GREEN}${SYMBOL_ARROW}${COLOR_RESET} Converted:"
                echo -e "  ${COLOR_WHITE}From:${COLOR_RESET} $filename"
                echo -e "  ${COLOR_WHITE}To:${COLOR_RESET}   $new_filename"
                [[ "$recursive" == true && "$filedir" != "$directory" ]] && \
                    echo -e "  ${COLOR_CYAN}In:${COLOR_RESET}   ${filedir#$directory/}"
                log_message "CONVERT" "Success: $file -> $new_path"
                ((converted_count++))
                ((STATS[files_renamed]++))
            else
                log_error "Failed to convert: $filename"
                ((error_count++))
            fi
        fi
    done < <(find "$directory" $depth_args -type f ! -path '*/.vmgr-trash/*' -iname "*.$source_ext" -print0 2>/dev/null)

    echo -ne "\r\033[K" # Clear progress line
    (( online > 0 )) && online_only_note "$online" "$online_bytes" picture

    if [[ "$dry_run" == true ]]; then
        log_info "Dry run complete - no files were actually converted"
    else
        log_success "Converted $converted_count out of $file_count .$source_ext files to .jpg"
        [[ $error_count -gt 0 ]] && log_warning "$error_count files failed to convert"
    fi
}

# Convert .jpeg files to .jpg (rename only - same format)
convert_jpeg_to_jpg() {
    local directory="$1"
    local dry_run="${2:-false}"
    local recursive="${3:-$IMAGE_RECURSIVE}"
    convert_images_to_jpg "$directory" "jpeg" "$dry_run" "$recursive" true
}

# Convert .png files to .jpg (requires ImageMagick)
convert_png_to_jpg() {
    local directory="$1"
    local dry_run="${2:-false}"
    local recursive="${3:-$IMAGE_RECURSIVE}"
    convert_images_to_jpg "$directory" "png" "$dry_run" "$recursive" false
}

# Convert .webp files to .jpg (requires ImageMagick)
convert_webp_to_jpg() {
    local directory="$1"
    local dry_run="${2:-false}"
    local recursive="${3:-$IMAGE_RECURSIVE}"
    convert_images_to_jpg "$directory" "webp" "$dry_run" "$recursive" false
}

# Convert .heic files to .jpg (requires ImageMagick with HEIC support)
convert_heic_to_jpg() {
    local directory="$1"
    local dry_run="${2:-false}"
    local recursive="${3:-$IMAGE_RECURSIVE}"
    convert_images_to_jpg "$directory" "heic" "$dry_run" "$recursive" false
}

# Convert all supported image formats to .jpg
convert_all_images_to_jpg() {
    local directory="$1"
    local dry_run="${2:-false}"
    local recursive="${3:-$IMAGE_RECURSIVE}"

    log_info "Converting all images to JPG in: $directory"
    echo ""

    # JPEG first (rename only, no ImageMagick needed)
    convert_jpeg_to_jpg "$directory" "$dry_run" "$recursive"
    echo ""

    # Check ImageMagick for the rest
    if check_imagemagick; then
        convert_png_to_jpg "$directory" "$dry_run" "$recursive"
        echo ""
        convert_webp_to_jpg "$directory" "$dry_run" "$recursive"
        echo ""
        convert_heic_to_jpg "$directory" "$dry_run" "$recursive"
    fi

    log_success "All image conversions complete"
}

################################################################################
# MODULE INITIALIZATION
################################################################################

# Return success to indicate module loaded
return 0
