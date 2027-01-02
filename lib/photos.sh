#!/usr/bin/env bash
#
# Video Manager Ultimate - Photos Module
# Part of the modular video management system
#
# Turns photos that are stored sideways with a note (the EXIF orientation tag) saying
# how the camera was held. Programs that ignore the note show them sideways; turning
# the picture itself and clearing the note makes them right everywhere.
#
# Dependencies: core.sh, logging.sh, platform.sh, utils.sh
# External: exiftool (finding them), jpegtran (turning without loss) or ImageMagick
#

# What an orientation number needs, for people
_photo_turn_name() {
    case "$1" in
        3)   echo "upside down" ;;
        6)   echo "turn right" ;;
        8)   echo "turn left" ;;
        2|4) echo "mirrored" ;;
        *)   echo "mirrored, turn" ;;
    esac
}

# Write a turned copy of photo $1 (orientation $2) to $3. Leaves PHOTO_LOSSLESS true when
# the picture data was only rearranged, false when it was compressed again. Returns 1
# when it could not be done, also for a damaged photo.
_photo_turned_copy() {
    local src="$1" out="$3" rc
    local -a how
    case "$2" in
        2) how=(-flip horizontal) ;;
        3) how=(-rotate 180) ;;
        4) how=(-flip vertical) ;;
        5) how=(-transpose) ;;
        6) how=(-rotate 90) ;;
        7) how=(-transverse) ;;
        8) how=(-rotate 270) ;;
        *) return 1 ;;
    esac
    PHOTO_LOSSLESS=false
    if command -v jpegtran >/dev/null 2>&1; then
        # -perfect refuses sizes whose edge would come out garbled; 2 means damaged
        jpegtran -copy all -perfect "${how[@]}" < "$src" > "$out" 2>/dev/null; rc=$?
        (( rc == 2 )) && return 1
        (( rc == 0 )) && PHOTO_LOSSLESS=true
    fi
    if [[ "$PHOTO_LOSSLESS" != true ]]; then
        command -v convert >/dev/null 2>&1 || return 1
        convert -regard-warnings jpeg:- -auto-orient -quality 95 jpeg:- < "$src" > "$out" 2>/dev/null || return 1
    fi
    [[ -s "$out" ]] || return 1
    # The note must go, or the photo is turned twice. The small preview inside the
    # file is still sideways: drop it, programs make their own.
    exiftool -q -q -m -n -overwrite_original '-IFD0:Orientation=1' '-XMP-tiff:Orientation=' '-IFD1:all=' "$out" >/dev/null 2>&1
}

# Turn photo $1 (orientation $2) in place. The original goes to the trash of folder $3
# under stamp $4, and both moves are recorded, so Undo puts the original back.
_photo_turn() {
    local file="$1" root="${3%/}" stamp="$4" tmp rel aside n=1
    tmp="${file%/*}/.vmgr-turn-$$.jpg"
    if ! _photo_turned_copy "$file" "$2" "$tmp"; then rm -f -- "$tmp"; return 1; fi
    touch -r "$file" -- "$tmp" 2>/dev/null
    if ! trash_file "$file" "$root" "$stamp"; then rm -f -- "$tmp"; return 1; fi
    if ! mv -n -- "$tmp" "$file" 2>/dev/null || [[ -e "$tmp" ]]; then
        move_exact "$TRASH_LAST_DEST" "$file"
        rm -f -- "$tmp"
        return 1
    fi
    rel="${file#"$root"/}"
    aside="$root/$VMGR_TRASH_DIR/$stamp/$rel"
    while [[ -e "$aside" ]]; do aside="$root/$VMGR_TRASH_DIR/$stamp/$rel.$((++n))"; done
    undo_record "$aside" "$file"
}

# Find the JPG photos in a folder whose note says they are sideways, and turn them.
# Args: $1 - folder, $2 - true to turn them, false to only list them,
#       $3 - true to look in subfolders too, $4 - true to ask first
turn_sideways_photos() {
    local directory="${1%/}" apply="${2:-false}" recursive="${3:-false}" ask="${4:-false}"
    local file line i stamp turned=0 lossy=0 failed=0
    local -a depth=() found=() turns=()
    [[ -n "$directory" ]] || directory=/
    if ! command -v exiftool >/dev/null 2>&1; then
        log_error "exiftool is needed to find sideways photos"
        log_info "Install with: sudo apt install libimage-exiftool-perl (macOS: brew install exiftool)"
        return 1
    fi
    [[ "$recursive" == true ]] || depth=(-maxdepth 1)

    log_info "Looking for sideways photos in: $directory"
    LOCAL_FILES=()
    while IFS= read -r -d '' file; do
        # exiftool reads the names one per line
        [[ "$file" == *$'\n'* ]] || LOCAL_FILES+=("$file")
    done < <(find "$directory" ${depth[@]+"${depth[@]}"} -type f ! -path '*/.vmgr-trash/*' ! -name '.*' \
        \( -iname '*.jpg' -o -iname '*.jpeg' \) -print0 2>/dev/null | sort -z)
    drop_online_only "$directory" picture
    STATS[files_processed]=$(( ${STATS[files_processed]:-0} + ${#LOCAL_FILES[@]} ))
    if (( ${#LOCAL_FILES[@]} == 0 )); then
        log_info "No JPG photos to look at"
        return 0
    fi

    while IFS= read -r line; do
        [[ "$line" =~ ^([2-8])\ (.+)$ ]] || continue
        turns+=("${BASH_REMATCH[1]}"); found+=("${BASH_REMATCH[2]}")
    done < <(printf '%s\n' "${LOCAL_FILES[@]}" | exiftool -q -q -m -n -fast2 \
        -if '$IFD0:Orientation and $IFD0:Orientation > 1' -p '$IFD0:Orientation $Directory/$FileName' -@ - 2>/dev/null)

    echo ""
    if (( ${#found[@]} == 0 )); then
        echo -e "${COLOR_BOLD}No photo here says it is sideways.${COLOR_RESET}"
        echo "  Photos without a note about it, such as many downloads, cannot be told apart this way."
        return 0
    fi
    for i in "${!found[@]}"; do
        if (( i >= 20 )) && [[ "$ask" == true ]]; then echo "  ... and $(( ${#found[@]} - i )) more"; break; fi
        printf '  %-15s %s\n' "$(_photo_turn_name "${turns[$i]}")" "${found[$i]#"$directory"/}"
    done
    echo ""
    echo -e "${COLOR_BOLD}$(plural ${#found[@]} "sideways photo")${COLOR_RESET}"

    if [[ "$DRY_RUN" == true || "$apply" != true ]]; then
        STATS[files_previewed]=$(( ${STATS[files_previewed]:-0} + ${#found[@]} ))
        if [[ "$DRY_RUN" == true ]]; then log_info "Dry run complete - no photos were turned"
        else echo -e "${COLOR_YELLOW}Report only. Run again with --apply to turn them (Undo puts the originals back).${COLOR_RESET}"; fi
        return 0
    fi
    if ! command -v jpegtran >/dev/null 2>&1; then
        if ! command -v convert >/dev/null 2>&1; then
            log_error "jpegtran is needed to turn photos"
            log_info "Install with: sudo apt install libjpeg-turbo-progs (macOS: brew install jpeg-turbo)"
            return 1
        fi
        log_warning "Without jpegtran the photos are compressed again, which loses a little quality"
        log_info "To avoid that: sudo apt install libjpeg-turbo-progs (macOS: brew install jpeg-turbo)"
    fi
    if [[ "$ask" == true ]] && ! ask_yes_no "Turn $(plural ${#found[@]} photo)? The originals go to the trash"; then
        log_info "Nothing was changed"
        return 0
    fi

    stamp="$(date +%Y%m%d-%H%M%S)"
    for i in "${!found[@]}"; do
        declare -F ui_progress >/dev/null && [[ -t 1 ]] && ui_progress $(( i + 1 )) ${#found[@]} "Turning"
        if _photo_turn "${found[$i]}" "${turns[$i]}" "$directory" "$stamp"; then
            turned=$(( turned + 1 ))
            [[ "$PHOTO_LOSSLESS" == true ]] || lossy=$(( lossy + 1 ))
            log_message "ROTATE" "Success: ${found[$i]}"
        else
            failed=$(( failed + 1 )); progress_break
            log_error "Could not turn, left as it was: ${found[$i]#"$directory"/}"
        fi
    done
    progress_break
    STATS[photos_turned]=$(( ${STATS[photos_turned]:-0} + turned ))
    log_success "Turned $(plural $turned photo), $(( turned - lossy )) without any loss of quality"
    echo "  The originals are in the trash of this folder until you empty it."
    (( failed == 0 ))
}

# Module loaded successfully
return 0
