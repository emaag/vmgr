#!/usr/bin/env bash
#
# Video Manager Ultimate - Photos Module
# Part of the modular video management system
#
# Turns photos that are stored sideways with a note (the EXIF orientation tag) saying
# how the camera was held. Programs that ignore the note show them sideways; turning
# the picture itself and clearing the note makes them right everywhere.
# Photos whose note is missing or wrong can be looked at with a small model that runs on
# this computer (photo_look.py).
#
# Dependencies: core.sh, logging.sh, platform.sh, utils.sh
# External: exiftool (finding them), jpegtran (turning without loss) or ImageMagick;
#   for looking: python3 with onnxruntime, ImageMagick and curl (to get the model once)
#

PHOTO_MODEL_URL="https://huggingface.co/DuarteBarbosa/deep-image-orientation-detection/resolve/9bc7687b9fd5152e220084ca23e13e7fa1daec38/orientation_model_v2_0.9882.onnx"
PHOTO_MODEL_SHA256="cffe911c1dff47fbfbbd90110aaab9c07134645c460d35b3ae8832079bea91ba"
PHOTO_MODEL="${PHOTO_MODEL:-${XDG_DATA_HOME:-$HOME/.local/share}/vmgr/photo-orientation.onnx}"
PHOTO_PREVIEW_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/vmgr/photo-check"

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
        # convert has other names for the mirrored ones
        case "$2" in 2) how=(-flop) ;; 4) how=(-flip) ;; esac
        convert -regard-warnings jpeg:- "${how[@]}" -quality 95 jpeg:- < "$src" > "$out" 2>/dev/null || return 1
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

# A python that has onnxruntime, in PHOTO_PYTHON. whisper-ctranslate2 brings one along.
_photo_find_python() {
    local py whisper
    PHOTO_PYTHON=""
    whisper="$(command -v whisper-ctranslate2 2>/dev/null)"
    [[ -n "$whisper" ]] && whisper="$(head -n 1 "$whisper" 2>/dev/null | sed -n 's/^#!\(\/[^ ]*\).*/\1/p')"
    for py in python3 "$whisper"; do
        [[ -n "$py" ]] && "$py" -c 'import numpy, onnxruntime' >/dev/null 2>&1 || continue
        PHOTO_PYTHON="$py"; return 0
    done
    log_error "Looking at photos needs python3 with onnxruntime"
    log_info "Install with: pip install onnxruntime"
    return 1
}

# Get the model once and check that it is the expected file. Args: $1 - true to ask first
_photo_get_model() {
    local part="$PHOTO_MODEL.part" sum
    [[ -s "$PHOTO_MODEL" ]] && return 0
    if [[ "$1" == true ]] && ! ask_yes_no "This needs a model that is downloaded once (77 MB). Your photos stay on this computer. Get it?" y; then return 1; fi
    log_info "Getting the model (77 MB, only this once)"
    mkdir -p -- "${PHOTO_MODEL%/*}" || return 1
    if ! curl -fsSL --retry 2 -o "$part" "$PHOTO_MODEL_URL"; then
        rm -f -- "$part"; log_error "Could not download the model"; return 1
    fi
    if command -v sha256sum >/dev/null 2>&1; then sum="$(sha256sum < "$part")"; else sum="$(shasum -a 256 < "$part")"; fi
    if [[ "${sum%% *}" != "$PHOTO_MODEL_SHA256" ]]; then
        rm -f -- "$part"; log_error "The downloaded model is not the expected file, so it was not kept"; return 1
    fi
    mv -f -- "$part" "$PHOTO_MODEL"
}

# Look at the photos in PHOTO_REST. Fills PHOTO_LOOK_FILES and PHOTO_LOOK_TURNS (as
# orientation numbers) with what should be turned, in the order of the preview page,
# and PHOTO_UNSURE with the doubtful ones. Returns 1 if it stopped early.
_photo_look() {
    local total=${#PHOTO_REST[@]} index verdict turn seen=0 errors=0
    local -a ids=() unsure_ids=()
    PHOTO_LOOK_FILES=(); PHOTO_LOOK_TURNS=(); PHOTO_UNSURE=()
    rm -rf -- "$PHOTO_PREVIEW_DIR"
    (umask 077; mkdir -p -- "$PHOTO_PREVIEW_DIR") || return 1
    while IFS=$'\t' read -r index verdict; do
        [[ "$index" =~ ^[0-9]+$ ]] && (( index < total )) || continue
        seen=$(( seen + 1 ))
        declare -F ui_progress >/dev/null && [[ -t 1 ]] && ui_progress "$seen" "$total" "Looking"
        case "$verdict" in
            right) turn=6 ;; down) turn=3 ;; left) turn=8 ;;
            unsure) PHOTO_UNSURE+=("${PHOTO_REST[$index]}"); unsure_ids+=("$index"); continue ;;
            error) errors=$(( errors + 1 )); continue ;;
            *) continue ;;
        esac
        ids+=("$index"); PHOTO_LOOK_FILES+=("${PHOTO_REST[$index]}"); PHOTO_LOOK_TURNS+=("$turn")
    done < <(printf '%s\0' "${PHOTO_REST[@]}" | "$PHOTO_PYTHON" "${LIB_DIR:-lib}/photo_look.py" "$PHOTO_MODEL" "$PHOTO_PREVIEW_DIR" 2>/dev/null)
    progress_break
    (( errors == 0 )) || log_warning "$(plural $errors photo) could not be read"
    if (( seen < total )); then log_error "Looking stopped after $seen of $total photos"; return 1; fi
    _photo_preview_page
}

# The page that shows what would change. Uses the arrays of _photo_look.
_photo_preview_page() {
    local i name
    _photo_cell() { # NUMBER INDEX FILE
        name="${3##*/}"; name="${name//&/&amp;}"; name="${name//</&lt;}"; name="${name//>/&gt;}"
        printf '<figure><img src="%s.jpg" alt=""><figcaption><b>%s</b> %s</figcaption></figure>\n' "$2" "$1" "$name"
    }
    {
        cat <<'HTML'
<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Sideways photos</title><style>
body{margin:0;padding:24px;background:#111;color:#eee;font:15px/1.5 system-ui,sans-serif}
div{display:flex;flex-wrap:wrap;gap:14px}figure{margin:0;width:240px}
img{width:240px;height:240px;object-fit:contain;background:#1c1c1c}
figcaption{font-size:13px;color:#bbb;overflow-wrap:anywhere}b{color:#fff;font-size:16px}</style></head><body>
HTML
        echo "<h1>$(plural ${#ids[@]} photo) to turn, shown as after turning</h1><p>These should all be upright. Note the number of any that is not.</p><div>"
        for i in "${!ids[@]}"; do _photo_cell $(( i + 1 )) "${ids[$i]}" "${PHOTO_LOOK_FILES[$i]}"; done
        echo "</div>"
        if (( ${#unsure_ids[@]} > 0 )); then
            echo "<h1>Not sure: $(plural ${#unsure_ids[@]} photo), left as they are</h1><div>"
            for i in "${!unsure_ids[@]}"; do _photo_cell "" "${unsure_ids[$i]}" "${PHOTO_UNSURE[$i]}"; done
            echo "</div>"
        fi
        echo "</body></html>"
    } > "$PHOTO_PREVIEW_DIR/index.html"
}

# Take the numbers in $1 ("3, 17") out of the photos that would be turned
_photo_leave_out() {
    local i
    for i in ${1//[^0-9]/ }; do
        i=$(( 10#$i - 1 ))
        (( i >= 0 )) && unset "PHOTO_LOOK_FILES[$i]" "PHOTO_LOOK_TURNS[$i]"
    done
    PHOTO_LOOK_FILES=(${PHOTO_LOOK_FILES[@]+"${PHOTO_LOOK_FILES[@]}"})
    PHOTO_LOOK_TURNS=(${PHOTO_LOOK_TURNS[@]+"${PHOTO_LOOK_TURNS[@]}"})
}

# Is there a tool to turn photos with? Warns when it loses some quality.
_photo_can_turn() {
    command -v jpegtran >/dev/null 2>&1 && return 0
    if ! command -v convert >/dev/null 2>&1; then
        log_error "jpegtran is needed to turn photos"
        log_info "Install with: sudo apt install libjpeg-turbo-progs (macOS: brew install jpeg-turbo)"
        return 1
    fi
    log_warning "Without jpegtran the photos are compressed again, which loses a little quality"
    log_info "To avoid that: sudo apt install libjpeg-turbo-progs (macOS: brew install jpeg-turbo)"
}

# Turn the photos of array $1 as the orientation numbers of array $2 say.
# Args: $3 - folder. Returns 1 if any could not be turned.
_photo_turn_all() {
    local -n _files="$1" _turns="$2"
    local root="$3" i stamp turned=0 lossy=0 failed=0
    stamp="$(date +%Y%m%d-%H%M%S)"
    for i in "${!_files[@]}"; do
        declare -F ui_progress >/dev/null && [[ -t 1 ]] && ui_progress $(( i + 1 )) ${#_files[@]} "Turning"
        if _photo_turn "${_files[$i]}" "${_turns[$i]}" "$root" "$stamp"; then
            turned=$(( turned + 1 ))
            [[ "$PHOTO_LOSSLESS" == true ]] || lossy=$(( lossy + 1 ))
            log_message "ROTATE" "Success: ${_files[$i]}"
        else
            failed=$(( failed + 1 )); progress_break
            log_error "Could not turn, left as it was: ${_files[$i]#"$root"/}"
        fi
    done
    progress_break
    STATS[photos_turned]=$(( ${STATS[photos_turned]:-0} + turned ))
    log_success "Turned $(plural $turned photo), $(( turned - lossy )) without any loss of quality"
    (( turned == 0 )) || echo "  The originals are in the trash of this folder until you empty it."
    (( failed == 0 ))
}

# List photos with the turn they need. Args: $1 files array, $2 turns array, $3 folder,
# $4 true to stop after 20
_photo_list() {
    local -n _files="$1" _turns="$2"
    local i
    for i in "${!_files[@]}"; do
        if (( i >= 20 )) && [[ "$4" == true ]]; then echo "  ... and $(( ${#_files[@]} - i )) more"; break; fi
        printf '  %-15s %s\n' "$(_photo_turn_name "${_turns[$i]}")" "${_files[$i]#"$3"/}"
    done
    echo ""
}

# The photos of PHOTO_REST: look, show, and turn. Args as turn_sideways_photos, without $3
_photo_look_and_turn() {
    local directory="$1" apply="$2" ask="$3" leave="" rc=0
    command -v convert >/dev/null 2>&1 || { check_imagemagick; return 1; }
    _photo_find_python && _photo_get_model "$ask" || return 1
    _photo_look || return 1
    echo -e "${COLOR_BOLD}$(plural ${#PHOTO_LOOK_FILES[@]} photo) to turn, $(plural ${#PHOTO_UNSURE[@]} "unsure one") left alone${COLOR_RESET}"
    if (( ${#PHOTO_LOOK_FILES[@]} + ${#PHOTO_UNSURE[@]} == 0 )); then rm -rf -- "$PHOTO_PREVIEW_DIR"; return 0; fi
    echo ""
    _photo_list PHOTO_LOOK_FILES PHOTO_LOOK_TURNS "$directory" "$ask"
    if [[ "$ask" == true ]]; then gallery_open "$PHOTO_PREVIEW_DIR/index.html"
    else echo "See them in your browser: $PHOTO_PREVIEW_DIR/index.html"; fi

    if [[ "$DRY_RUN" == true || "$apply" != true ]]; then
        STATS[files_previewed]=$(( ${STATS[files_previewed]:-0} + ${#PHOTO_LOOK_FILES[@]} ))
        echo -e "${COLOR_YELLOW}No photos were turned.${COLOR_RESET}"
        return 0
    fi
    if (( ${#PHOTO_LOOK_FILES[@]} > 0 )) && _photo_can_turn; then
        if [[ "$ask" == true ]]; then
            echo "  A page with these photos, as they would look, opens in your browser."
            ui_ask leave "Numbers that are not upright there, to leave alone (Enter: none)"
            _photo_leave_out "$leave"
        fi
        if (( ${#PHOTO_LOOK_FILES[@]} == 0 )); then log_info "Nothing was changed"
        elif [[ "$ask" == true ]] && ! ask_yes_no "Turn $(plural ${#PHOTO_LOOK_FILES[@]} photo)? The originals go to the trash"; then
            log_info "Nothing was changed"
        else
            _photo_turn_all PHOTO_LOOK_FILES PHOTO_LOOK_TURNS "$directory" || rc=1
        fi
    fi
    [[ "$ask" == true ]] && rm -rf -- "$PHOTO_PREVIEW_DIR"
    return "$rc"
}

# Find the JPG photos in a folder that are sideways, and turn them. First the ones whose
# note says so, then, when asked to look, the others.
# Args: $1 - folder, $2 - true to turn them, false to only list them,
#       $3 - true to look in subfolders too, $4 - true to ask first,
#       $5 - true to look at the pictures themselves ($4 true: offers it)
turn_sideways_photos() {
    local directory="${1%/}" apply="${2:-false}" recursive="${3:-false}" ask="${4:-false}" look="${5:-false}"
    local file line rc=0
    local -a depth=()
    local -A noted=()
    PHOTO_FOUND=(); PHOTO_TURNS=(); PHOTO_REST=()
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
        # exiftool prints the names one per line
        [[ "$file" == *$'\n'* ]] || LOCAL_FILES+=("$file")
    done < <(find "$directory" ${depth[@]+"${depth[@]}"} -type f ! -path '*/.vmgr-trash/*' ! -name '.*' \
        \( -iname '*.jpg' -o -iname '*.jpeg' \) -print0 2>/dev/null | sort -z)
    drop_online_only "$directory" picture
    STATS[files_processed]=$(( ${STATS[files_processed]:-0} + ${#LOCAL_FILES[@]} ))
    if (( ${#LOCAL_FILES[@]} == 0 )); then
        log_info "No JPG photos to look at"
        return 0
    fi

    # Several at once: on a network drive most of the time is waiting. Few per run, so
    # that each one's lines arrive in one piece
    while IFS= read -r line; do
        [[ "$line" =~ ^(.+)$'\t'([2-8])$ ]] || continue
        PHOTO_FOUND+=("${BASH_REMATCH[1]}"); PHOTO_TURNS+=("${BASH_REMATCH[2]}"); noted["${BASH_REMATCH[1]}"]=1
    done < <(printf '%s\0' "${LOCAL_FILES[@]}" | xargs -0 -n 12 -P 8 exiftool -q -q -m -n -fast2 \
        -if '$IFD0:Orientation and $IFD0:Orientation > 1' -p '$Directory/$FileName'$'\t''$IFD0:Orientation' 2>/dev/null | sort)
    for file in "${LOCAL_FILES[@]}"; do [[ -n "${noted["$file"]:-}" ]] || PHOTO_REST+=("$file"); done

    echo ""
    if (( ${#PHOTO_FOUND[@]} == 0 )); then
        echo -e "${COLOR_BOLD}No photo here says it is sideways.${COLOR_RESET}"
        [[ "$look" == true || "$ask" == true ]] || echo "  Only the note inside each photo was checked. Add --look to check the pictures themselves."
    else
        _photo_list PHOTO_FOUND PHOTO_TURNS "$directory" "$ask"
        echo -e "${COLOR_BOLD}$(plural ${#PHOTO_FOUND[@]} "sideways photo")${COLOR_RESET}"
        if [[ "$DRY_RUN" == true || "$apply" != true ]]; then
            STATS[files_previewed]=$(( ${STATS[files_previewed]:-0} + ${#PHOTO_FOUND[@]} ))
            if [[ "$DRY_RUN" == true ]]; then log_info "Dry run complete - no photos were turned"
            else echo -e "${COLOR_YELLOW}Report only. Run again with --apply to turn them (Undo puts the originals back).${COLOR_RESET}"; fi
        elif ! _photo_can_turn; then return 1
        elif [[ "$ask" == true ]] && ! ask_yes_no "Turn $(plural ${#PHOTO_FOUND[@]} photo)? The originals go to the trash"; then
            log_info "Nothing was changed"
        else
            _photo_turn_all PHOTO_FOUND PHOTO_TURNS "$directory" || rc=1
        fi
    fi

    (( ${#PHOTO_REST[@]} > 0 )) || return "$rc"
    if [[ "$ask" == true && "$look" != true ]]; then
        echo ""
        echo "  The note inside a photo can be missing or wrong. The pictures themselves can be"
        echo "  checked too, on this computer: 2 to 3 seconds each, so about $(( ${#PHOTO_REST[@]} / 24 + 1 )) min here."
        ask_yes_no "Look at the other $(plural ${#PHOTO_REST[@]} photo)?" y && look=true
    fi
    if [[ "$look" == true ]]; then _photo_look_and_turn "$directory" "$apply" "$ask" || rc=1; fi
    return "$rc"
}

# Module loaded successfully
return 0
