#!/bin/bash

################################################################################
#
# VIDEO MANAGER ULTIMATE - THEME MODULE
#
# Shared look-and-feel helpers for the interactive menus: palette, boxed
# header pieces, menu items, status chips and single-keypress input.
#
# Modern output (256 colors, box drawing) is used when the terminal supports it.
# NO_COLOR / TERM=dumb drop every escape code (see core.sh) and a non-UTF-8
# locale or the linux console swaps the glyphs for ASCII.
#
# Module: theme.sh
# Dependencies: core.sh
#
################################################################################

# ── Preferences ──────────────────────────────────────────────────────────────
# How vmgr looks is remembered on its own, apart from the settings profiles:
# theme, covers (on/off), rounded (on/off), library (the folder the home screen describes) and
# sort_incoming, sort_stars, sort_studios (where Sort New Videos works).
UI_PREFS_FILE="${UI_PREFS_FILE:-$HOME/.config/vmgr/look}"

# ui_pref KEY: print a saved preference
ui_pref() { sed -n "s/^$1=//p" "$UI_PREFS_FILE" 2>/dev/null | tail -n 1; }

# ui_pref_set KEY VALUE
ui_pref_set() {
    local rest tmp
    mkdir -p "${UI_PREFS_FILE%/*}" 2>/dev/null && tmp="$(mktemp "$UI_PREFS_FILE.XXXXXX" 2>/dev/null)" || return 1
    rest="$(grep -v "^$1=" "$UI_PREFS_FILE" 2>/dev/null)"
    { [[ -n "$rest" ]] && printf '%s\n' "$rest"; printf '%s=%s\n' "$1" "$2"; } > "$tmp"
    mv -f -- "$tmp" "$UI_PREFS_FILE"
}

# ── Palette ──────────────────────────────────────────────────────────────────
# 256-color when the terminal advertises it, otherwise the 16-color codes core.sh
# already defines. In plain mode (NO_COLOR) every one of these is empty.
UI_THEMES=(ocean neon cherry midnight gold plain)
UI_THEME=""
UI_GRADIENT=()          # colors the header title runs through

_ui_rich() { [[ "${COLORTERM:-}" == *truecolor* || "${COLORTERM:-}" == *24bit* || "${TERM:-}" == *256color* ]]; }

# Put a theme's colors in UI_P: accent title ok warn err dim, then its gradient
_ui_theme_colors() {
    case "$1" in
        ocean)    UI_P=(81 222 114 215 203 245  81 117 153 189 222) ;;
        neon)     UI_P=(213 87 84 227 197 246  199 205 213 177 141 105 87) ;;
        cherry)   UI_P=(204 224 151 216 196 244  197 204 211 218 224) ;;
        midnight) UI_P=(105 189 115 180 174 243  63 99 105 147 189) ;;
        gold)     UI_P=(220 230 150 208 167 244  172 178 214 220 229) ;;
        *) return 1 ;;
    esac
}

# ui_set_theme NAME: switch the colors of everything drawn from now on. Returns 1 for
# a name that does not exist.
ui_set_theme() {
    local name="${1:-ocean}" UI_P=()
    [[ " ${UI_THEMES[*]} " == *" $name "* ]] || return 1
    UI_THEME="$name"
    UI_GRADIENT=()
    if [[ -n "${_VM_NC+x}" ]]; then
        UI_ACCENT=""; UI_TITLE=""; UI_OK=""; UI_WARN=""; UI_ERR=""; UI_DIM=""
        UI_CHIP=""; UI_CHIP_TOGGLE=""; UI_CHIP_BACK=""
    elif [[ "$name" == plain ]]; then
        UI_ACCENT=""; UI_TITLE=$'\033[1m'; UI_OK=""; UI_WARN=""; UI_ERR=$'\033[1m'; UI_DIM=$'\033[2m'
        UI_CHIP=$'\033[7m'; UI_CHIP_TOGGLE=$'\033[7m'; UI_CHIP_BACK=$'\033[7m'
    elif _ui_rich; then
        _ui_theme_colors "$name"
        UI_ACCENT=$'\033[38;5;'"${UI_P[0]}m"
        UI_TITLE=$'\033[1;38;5;'"${UI_P[1]}m"
        UI_OK=$'\033[38;5;'"${UI_P[2]}m"
        UI_WARN=$'\033[38;5;'"${UI_P[3]}m"
        UI_ERR=$'\033[38;5;'"${UI_P[4]}m"
        UI_DIM=$'\033[38;5;'"${UI_P[5]}m"
        UI_CHIP=$'\033[1;38;5;16;48;5;'"${UI_P[0]}m"
        UI_CHIP_TOGGLE=$'\033[1;38;5;16;48;5;'"${UI_P[3]}m"
        UI_CHIP_BACK=$'\033[1;38;5;16;48;5;'"${UI_P[5]}m"
        UI_GRADIENT=("${UI_P[@]:6}")
    else
        UI_ACCENT="$COLOR_BRIGHT_CYAN"
        UI_TITLE="$COLOR_BRIGHT_YELLOW"
        UI_OK="$COLOR_BRIGHT_GREEN"
        UI_WARN="$COLOR_YELLOW"
        UI_ERR="$COLOR_RED"
        UI_DIM=$'\033[2m'
        UI_CHIP=$'\033[1;30;46m'
        UI_CHIP_TOGGLE=$'\033[1;30;43m'
        UI_CHIP_BACK=$'\033[1;30;47m'
    fi
}
ui_set_theme "$(ui_pref theme)" || ui_set_theme ocean

# _ui_blend TEXT VAR: TEXT running through the theme's gradient, bold
_ui_blend() {
    local out="" i n=${#1} g=${#UI_GRADIENT[@]} c last=""
    if (( g == 0 || n == 0 )); then printf -v "$2" '%s' "$UI_TITLE$1$COLOR_RESET"; return; fi
    for (( i = 0; i < n; i++ )); do
        c="${UI_GRADIENT[$(( i * g / n ))]}"
        [[ "$c" != "$last" ]] && out+=$'\033[1;38;5;'"${c}m"
        last="$c"; out+="${1:i:1}"
    done
    printf -v "$2" '%s' "$out$COLOR_RESET"
}

# _ui_swatch NAME: a strip of the theme's colors
_ui_swatch() {
    local UI_P=() c
    _ui_rich && [[ -z "${_VM_NC+x}" ]] && _ui_theme_colors "$1" || return 0
    for c in "${UI_P[@]:6}" "${UI_P[@]:2:3}"; do printf '\033[48;5;%sm   ' "$c"; done
    printf '%s' "$COLOR_RESET"
}

# ── Pictures ─────────────────────────────────────────────────────────────────
# Drawn with colored characters by chafa, so they work in any color terminal.

# Can pictures be shown? (chafa, colors, and not switched off)
ui_pictures_on() {
    [[ "${UI_COVERS:-$(ui_pref covers)}" != off && -z "${_VM_NC+x}" && "$UI_THEME" != plain ]] && (( ! _VM_ASCII )) &&
        _ui_rich && command -v chafa >/dev/null 2>&1
}

# ui_picture FILE COLUMNS ROWS: put the picture's lines in UI_PIC. Returns 1 when it
# cannot be drawn.
ui_picture() {
    local colors=256
    # Windows Terminal has full color but does not set COLORTERM under WSL
    [[ "${COLORTERM:-}" == *truecolor* || "${COLORTERM:-}" == *24bit* || -n "${WT_SESSION:-}" ]] && colors=full
    mapfile -t UI_PIC < <(chafa -f symbols -c "$colors" -s "$2x$3" "$1" 2>/dev/null </dev/null | sed $'s/\033\\[?25[lh]//g')
    (( ${#UI_PIC[@]} > 0 ))
}

UI_SIXEL="${UI_SIXEL:-}"      # on or off: can the terminal show real pictures? Empty: ask it
UI_CELL_W=10; UI_CELL_H=20    # pixels in one character cell
UI_PIC_ROWS=0                 # rows a real picture reaches up from the line that holds it

# Can the terminal show real pictures (sixel)? Asks it once, and needs img2sixel.
ui_sixel_on() {
    if [[ -z "$UI_SIXEL" ]]; then
        UI_SIXEL=off
        if [[ -t 0 && -t 1 ]] && command -v img2sixel >/dev/null 2>&1; then
            local reply="" size=$'\033''\[6;([0-9]+);([0-9]+)t'
            # the cell size, then what the terminal can do: every terminal answers the second
            printf '\033[16t\033[c'
            IFS= read -rs -d c -t 0.5 reply
            [[ "${reply##*\?};" == *";4;"* ]] && UI_SIXEL=on
            if [[ "$reply" =~ $size ]] && (( BASH_REMATCH[1] > 0 && BASH_REMATCH[2] > 0 )); then
                UI_CELL_H=${BASH_REMATCH[1]}; UI_CELL_W=${BASH_REMATCH[2]}
            fi
        fi
    fi
    [[ "$UI_SIXEL" == on ]]
}

# ui_sixel FILE COLUMNS ROWS: put a real picture that fits the space in UI_SIXEL_DATA.
# Returns 1 when it cannot be made.
ui_sixel() {
    local w=$(( $2 * UI_CELL_W )) h=$(( $3 * UI_CELL_H / 6 * 6 ))      # sixels are 6 pixels high
    local size='^[^"]*"[0-9]+;[0-9]+;([0-9]+);'
    UI_SIXEL_DATA="$(img2sixel -S -h "$h" "$1" 2>/dev/null </dev/null | tr -d '\r\n')"
    [[ "${UI_SIXEL_DATA:0:80}" =~ $size ]] || { UI_SIXEL_DATA=""; return 1; }
    if (( BASH_REMATCH[1] > w )); then
        UI_SIXEL_DATA="$(img2sixel -S -w "$w" "$1" 2>/dev/null </dev/null | tr -d '\r\n')"
    fi
    [[ -n "$UI_SIXEL_DATA" ]]
}

# ── Glyphs ───────────────────────────────────────────────────────────────────
if (( _VM_ASCII )); then
    UI_TL="+"; UI_TR="+"; UI_BL="+"; UI_BR="+"; UI_H="-"; UI_V="|"
    UI_DOT_ON="*"; UI_DOT_OFF="o"; UI_BAR="|"; UI_PROMPT=">"; UI_ELLIPSIS="..."; UI_SEP="-"
    UI_BAR_FULL="#"; UI_BAR_EMPTY="-"; UI_ARROW="->"; UI_PLAY=">"; UI_WARN_MARK="!"
else
    UI_TL="╭"; UI_TR="╮"; UI_BL="╰"; UI_BR="╯"; UI_H="─"; UI_V="│"
    UI_DOT_ON="●"; UI_DOT_OFF="○"; UI_BAR="▍"; UI_PROMPT="❯"; UI_ELLIPSIS="…"; UI_SEP="·"
    UI_BAR_FULL="█"; UI_BAR_EMPTY="░"; UI_ARROW="→"; UI_PLAY="▶"; UI_WARN_MARK="⚠"
fi

# Round ends for highlights. Off unless chosen: the two half circles are not in every
# font (Nerd Fonts have them, and Windows Terminal draws them itself).
UI_CAP_L=$'\xee\x82\xb6'; UI_CAP_R=$'\xee\x82\xb4'
UI_ROUNDED=false
(( ! _VM_ASCII )) && [[ "$(ui_pref rounded)" == on ]] && UI_ROUNDED=true

# _ui_pill TEXT CHIP VAR: TEXT on the background of CHIP (one of the UI_CHIP colors).
# With rounded corners on, the space at each end of TEXT becomes a round end, so the
# width stays the same. Without 256 colors, or without those spaces, it stays square.
_ui_pill() {
    local cap
    if [[ "$UI_ROUNDED" == true && "$1" == " "?*" " && "$2" =~ 48\;5\;([0-9]+)m ]]; then
        cap=$'\033[0;38;5;'"${BASH_REMATCH[1]}m"
        printf -v "$3" '%s' "$cap$UI_CAP_L$2${1:1:${#1}-2}$cap$UI_CAP_R$COLOR_RESET"
    else
        printf -v "$3" '%s' "$2$1$COLOR_RESET"
    fi
}

UI_MAX_WIDTH=96
UI_PROGRESS_ACTIVE=0
UI_LABEL_WIDTH=26

# ── Geometry ─────────────────────────────────────────────────────────────────

# Set UI_W to the box width: UI_MAX_WIDTH, or the terminal width if narrower.
_ui_measure() {
    local cols="${COLUMNS:-0}"
    (( cols > 0 )) || cols="$(tput cols 2>/dev/null || echo 80)"
    UI_W=$UI_MAX_WIDTH
    (( cols < UI_W )) && UI_W=$cols
    (( UI_W < 30 )) && UI_W=30
    UI_LABEL_WIDTH=26
    (( UI_W >= 80 )) && UI_LABEL_WIDTH=36
    return 0
}

# Repeat string $1 $2 times into variable $3 (no subshell).
_ui_repeat() {
    local out="" i
    for (( i = 0; i < $2; i++ )); do out+="$1"; done
    printf -v "$3" '%s' "$out"
}

# Shorten path $1 to at most $2 characters: ~ for $HOME, leading … when cut.
# Result goes into the variable named $3.
_ui_short_path() {
    local p="$1" max="$2"
    [[ -n "${HOME:-}" && "$p" == "$HOME"* ]] && p="~${p#"$HOME"}"
    if (( ${#p} > max )); then
        p="${UI_ELLIPSIS}${p: -$(( max - ${#UI_ELLIPSIS} ))}"
    fi
    printf -v "$3" '%s' "$p"
}

# ── Boxes ────────────────────────────────────────────────────────────────────

# ui_box_top / ui_box_bottom: the frame edges, in the accent color.
ui_box_top() {
    local rule label=""
    _ui_measure
    if [[ -n "${1:-}" ]]; then
        label=" $1 "
        _ui_repeat "$UI_H" $(( UI_W - 3 - ${#label} )) rule
        printf '%s%s%s%s%s%s%s%s%s%s%s\n' "$UI_ACCENT" "$UI_TL" "$UI_H" "$COLOR_RESET" \
            "$UI_TITLE" "$label" "$COLOR_RESET" "$UI_ACCENT" "$rule" "$UI_TR" "$COLOR_RESET"
    else
        _ui_repeat "$UI_H" $(( UI_W - 2 )) rule
        printf '%s%s%s%s%s\n' "$UI_ACCENT" "$UI_TL" "$rule" "$UI_TR" "$COLOR_RESET"
    fi
}
ui_box_bottom() {
    local rule; _ui_measure; _ui_repeat "$UI_H" $(( UI_W - 2 )) rule
    printf '%s%s%s%s%s\n' "$UI_ACCENT" "$UI_BL" "$rule" "$UI_BR" "$COLOR_RESET"
}

# ui_box_row PLAIN_LEFT STYLED_LEFT PLAIN_RIGHT STYLED_RIGHT
# One framed row with text at both edges. The plain strings give the visible
# width (escape codes excluded); the styled strings are what gets printed.
ui_box_row() {
    local pl="$1" sl="$2" pr="$3" sr="$4" gap
    _ui_measure
    gap=$(( UI_W - 4 - ${#pl} - ${#pr} ))
    (( gap < 1 )) && gap=1
    printf '%s%s%s %s%*s%s %s%s%s\n' \
        "$UI_ACCENT" "$UI_V" "$COLOR_RESET" "$sl" "$gap" "" "$sr" \
        "$UI_ACCENT" "$UI_V" "$COLOR_RESET"
}

# ── Menu pieces ──────────────────────────────────────────────────────────────

# ui_title TEXT: section heading with an accent bar.
ui_title() {
    printf '  %s%s%s %s%s%s\n\n' "$UI_ACCENT" "$UI_BAR" "$COLOR_RESET" "$UI_TITLE" "$1" "$COLOR_RESET"
}

# ui_section TEXT: small dim label above a group of items.
ui_section() {
    printf '  %s%s%s\n' "$UI_DIM" "$1" "$COLOR_RESET"
}

# ui_kv LABEL VALUE: a "label  value" line, label dimmed in a fixed column.
ui_kv() {
    printf '  %s%-22s%s %s%s%s\n' "$UI_DIM" "$1" "$COLOR_RESET" "$COLOR_WHITE" "$2" "$COLOR_RESET"
}

# ui_item KEY LABEL [DESC] [KIND]
# One selectable row. KIND: default | toggle | back. The key is drawn as a
# colored chip, or as [K] when colors are off.
ui_item() {
    local key="$1" label="$2" desc="${3:-}" kind="${4:-default}" chip
    case "$kind" in
        toggle) chip="$UI_CHIP_TOGGLE" ;;
        back)   chip="$UI_CHIP_BACK" ;;
        *)      chip="$UI_CHIP" ;;
    esac
    [[ -n "${UI_BUFFERED:-}" ]] && printf '\x1e%s\x1f' "$key"     # see ui_draw
    if [[ -n "$chip" ]]; then
        _ui_pill " $key " "$chip" chip
        printf '  %s  ' "$chip"
    else
        printf '  [%s]  ' "$key"
    fi
    if [[ -n "$desc" ]]; then
        _ui_measure
        if (( 7 + UI_LABEL_WIDTH + 1 + ${#desc} > UI_W )); then
            # Too wide for one line: label here, description beneath it
            printf '%s%s%s\n       %s%s%s\n' "$COLOR_BOLD" "$label" "$COLOR_RESET" "$UI_DIM" "$desc" "$COLOR_RESET"
        else
            printf '%s%-*s%s %s%s%s\n' "$COLOR_BOLD" "$UI_LABEL_WIDTH" "$label" "$COLOR_RESET" "$UI_DIM" "$desc" "$COLOR_RESET"
        fi
    else
        printf '%s%s%s\n' "$COLOR_BOLD" "$label" "$COLOR_RESET"
    fi
}

# ui_item_toggle KEY LABEL STATE: an on/off row; STATE is "true" for on.
ui_item_toggle() {
    local state
    if [[ "$3" == true ]]; then
        state="${UI_OK}${UI_DOT_ON} ON${COLOR_RESET}"
    else
        state="${UI_DIM}${UI_DOT_OFF} OFF${COLOR_RESET}"
    fi
    ui_item "$1" "$2" "$state" toggle
}

# ui_hint_line KEY LABEL [KEY LABEL ...]: one footer line of key hints, with
# the keys in the accent color and their labels dimmed.
ui_hint_line() {
    local line="${UI_HINT_INDENT:-}"
    while (( $# >= 2 )); do
        line+="${UI_ACCENT}${1}${COLOR_RESET} ${UI_DIM}${2}${COLOR_RESET}  "
        shift 2
    done
    printf '%s\033[K\n' "$line"
}

# ui_prompt [TEXT]: the line shown before a single keypress is read.
ui_prompt() {
    local how="press a key"
    if [[ -n "${UI_BUFFERED:-}" ]]; then
        if (( _VM_ASCII )); then how="arrows + Enter, or press a key"; else how="↑↓ Enter, or press a key"; fi
    fi
    [[ -n "${UI_HELP_KEY:-}" ]] && how+="; ? for help"
    printf '\n  %s%s%s %s %s(%s)%s ' \
        "$UI_ACCENT" "$UI_PROMPT" "$COLOR_RESET" "${1:-Select option}" "$UI_DIM" "$how" "$COLOR_RESET"
}

# ── Progress and results ─────────────────────────────────────────────────────

# _ui_bar N TOTAL WIDTH VAR PLAINVAR: a small bar with "n of total" behind it
_ui_bar() {
    local n="$1" total="$2" on off fill=0
    (( total > 0 )) && fill=$(( n * $3 / total ))
    (( n > 0 && fill == 0 )) && fill=1
    _ui_repeat "$UI_BAR_FULL" "$fill" on
    _ui_repeat "$UI_BAR_EMPTY" $(( $3 - fill )) off
    printf -v "$5" '%s%s  %s of %s' "$on" "$off" "$n" "$total"
    printf -v "$4" '%s%s%s%s%s  %s of %s' "$UI_ACCENT" "$on" "$UI_DIM" "$off" "$COLOR_RESET" "$n" "$total"
}

# ui_progress CURRENT TOTAL [LABEL] [DETAIL]: redraw one progress line in place
#   Processing  ████████░░░░░░░░  50%  (25/50)  current-file.mp4
# Does nothing when stdout is not a terminal, so logs and pipes stay clean.
# Call ui_progress_clear to wipe the line when you are done with it.
ui_progress() {
    [[ -t 1 ]] || return 0
    local current="$1" total="$2" label="${3:-Processing}" detail="${4:-}" pct width filled bar_on bar_off
    (( total > 0 )) || return 0
    (( current > total )) && current=$total
    UI_PROGRESS_ACTIVE=1
    _ui_measure
    pct=$(( current * 100 / total ))
    width=$(( UI_W - 36 ))
    (( width < 10 )) && width=10
    (( width > 30 )) && width=30
    filled=$(( pct * width / 100 ))
    _ui_repeat "$UI_BAR_FULL" "$filled" bar_on
    _ui_repeat "$UI_BAR_EMPTY" $(( width - filled )) bar_off
    [[ -n "$detail" ]] && detail="  ${detail:0:30}"
    printf '\r  %s%s%s  %s%s%s%s%s%s %3d%%  %s(%d/%d)%s%s\033[K' \
        "$UI_DIM" "$label" "$COLOR_RESET" \
        "$UI_ACCENT" "$bar_on" "$COLOR_RESET" "$UI_DIM" "$bar_off" "$COLOR_RESET" \
        "$pct" "$UI_DIM" "$current" "$total" "$detail" "$COLOR_RESET"
}

ui_progress_clear() {
    UI_PROGRESS_ACTIVE=0
    [[ -t 1 ]] && printf '\r\033[K'
    return 0
}

# ui_file_header NAME INDEX TOTAL ETA INFO: header for one item in a long batch.
#   ▶ name.mp4  [3/10]  ETA 2m5s
#     ████████░░░░░░░░░░░░  20%   model base · cpu · srt
# INDEX is the item being started, so the bar shows the items finished before it.
# A single item gets no bar: it would sit at 0% for the whole run.
ui_file_header() {
    local name="$1" idx="${2:-0}" total="${3:-0}" eta="${4:-}" info="${5:-}"
    local counter="" etatxt="" width=20 filled pct bar_on bar_off
    (( total > 0 )) && counter="  ${UI_TITLE}[${idx}/${total}]${COLOR_RESET}"
    [[ -n "$eta" ]] && etatxt="  ${UI_DIM}ETA ${COLOR_RESET}${UI_ACCENT}${eta}${COLOR_RESET}"
    printf '\n  %s%s%s %s%s%s%s%s\n' "$UI_ACCENT" "$UI_PLAY" "$COLOR_RESET" "$COLOR_BOLD" "$name" "$COLOR_RESET" "$counter" "$etatxt"
    if (( total > 1 )); then
        pct=$(( (idx - 1) * 100 / total ))
        (( pct < 0 )) && pct=0
        filled=$(( pct * width / 100 ))
        _ui_repeat "$UI_BAR_FULL" "$filled" bar_on
        _ui_repeat "$UI_BAR_EMPTY" $(( width - filled )) bar_off
        printf '    %s%s%s%s%s%s %3d%%   %s%s%s\n' "$UI_ACCENT" "$bar_on" "$COLOR_RESET" "$UI_DIM" "$bar_off" "$COLOR_RESET" "$pct" "$UI_DIM" "$info" "$COLOR_RESET"
    elif [[ -n "$info" ]]; then
        printf '    %s%s%s\n' "$UI_DIM" "$info" "$COLOR_RESET"
    fi
}

# ui_dup_group NUMBER COPIES SIZE: heading for one group of identical files.
ui_dup_group() {
    printf '\n  %sGroup %s%s  %s%s %s copies %s %s each%s\n' "$UI_TITLE" "$1" "$COLOR_RESET" \
        "$UI_DIM" "$UI_SEP" "$2" "$UI_SEP" "$3" "$COLOR_RESET"
}

# ui_dup_line KIND PATH: one file in a group. KIND is keep or extra.
ui_dup_line() {
    if [[ "$1" == keep ]]; then
        printf '    %s%s keep %s %s\n' "$UI_OK" "$SYMBOL_CHECK" "$COLOR_RESET" "$2"
    else
        printf '    %s%s extra%s %s%s%s\n' "$UI_ERR" "$SYMBOL_CROSS" "$COLOR_RESET" "$UI_DIM" "$2" "$COLOR_RESET"
    fi
}

# ui_change OLD NEW [DRY]: a before/after pair on two lines. DRY is "true" to
# mark it as a preview rather than something that happened.
ui_change() {
    local mark="${UI_OK}${SYMBOL_CHECK}${COLOR_RESET}" arrow="${UI_OK}"
    if [[ "${3:-false}" == true ]]; then
        mark="${UI_WARN}${UI_DOT_OFF}${COLOR_RESET}"; arrow="${UI_WARN}"
    fi
    printf '  %s %s%s%s\n' "$mark" "$UI_DIM" "$1" "$COLOR_RESET"
    printf '    %s%s %s%s\n' "$arrow" "$UI_ARROW" "$2" "$COLOR_RESET"
}

# ui_operation_start NAME: banner at the top of a running operation.
ui_operation_start() {
    local rule badge=""
    _ui_measure
    _ui_repeat "$UI_H" $(( UI_W - 2 )) rule
    if [[ "${DRY_RUN:-false}" == true ]]; then
        if [[ -n "$UI_CHIP_TOGGLE" ]]; then
            _ui_pill " DRY RUN " "$UI_CHIP_TOGGLE" badge
            badge="  $badge"
        else
            badge="  [DRY RUN]"
        fi
    fi
    printf '\n  %s%s%s %s%s%s%s\n  %s%s%s\n\n' \
        "$UI_ACCENT" "$UI_PLAY" "$COLOR_RESET" "$COLOR_BOLD" "$1" "$COLOR_RESET" "$badge" \
        "$UI_DIM" "$rule" "$COLOR_RESET"
}

# ui_summary_card NAME DURATION ERRORS LABEL VALUE [LABEL VALUE ...]
# The end-of-operation card: a title that reflects success or errors, the
# operation and its duration, then one row per statistic. Pass pairs with a
# non-zero VALUE only; with none it says nothing changed.
ui_summary_card() {
    local name="$1" duration="$2" errors="$3" title label value
    shift 3
    if (( errors > 0 )); then
        title="${UI_WARN_MARK} Done with ${errors} error(s)"
    elif [[ "${DRY_RUN:-false}" == true ]]; then
        title="${SYMBOL_CHECK} Dry run complete"
    else
        title="${SYMBOL_CHECK} Complete"
    fi
    ui_box_top "$title"
    ui_box_row "$name" "${COLOR_BOLD}${name}${COLOR_RESET}" "$duration" "${UI_DIM}${duration}${COLOR_RESET}"
    if (( $# == 0 )); then
        ui_box_row "Nothing to report" "${UI_DIM}Nothing to report${COLOR_RESET}" "" ""
    fi
    while (( $# >= 2 )); do
        label="$1"; value="$2"; shift 2
        local color="$COLOR_WHITE"
        # "%Label" "n/total" is a bar
        if [[ "$label" == %* ]]; then
            local bar plain
            _ui_bar "${value%/*}" "${value#*/}" 20 bar plain
            ui_box_row "${label#%}" "${UI_DIM}${label#%}${COLOR_RESET}" "$plain" "$bar"
            continue
        fi
        case "$label" in
            *rror*|*ailed*)   color="$UI_ERR" ;;
            *kipped*|*Low*)   color="$UI_WARN" ;;
            *)                color="$UI_OK" ;;
        esac
        ui_box_row "$label" "${UI_DIM}${label}${COLOR_RESET}" "$value" "${color}${value}${COLOR_RESET}"
    done
    ui_box_bottom
}

# ── Input ────────────────────────────────────────────────────────────────────

# ── Menus with a movable highlight ───────────────────────────────────────────
# ui_draw captures what a menu function prints, one array entry per screen line.
# ui_item marks its line with its key while UI_BUFFERED is set, which is how the lines
# that can be highlighted are found. ui_read_choice then moves the highlight.
UI_M_ACTIVE=0            # 1 between ui_draw and the choice
UI_M_FUNC=""             # the menu on screen
UI_M_LINES=(); UI_M_KEYS=()
UI_M_SEL=-1; UI_M_TOP=0; UI_M_ROWS=0
declare -gA UI_MENU_LAST=()   # menu function -> key of the item last used there

# Put line $1 in $2, highlighted when it is the selected one.
_ui_menu_line() {
    local text="${UI_M_LINES[$1]}" re=$'\033''\[[0-9;]*m'
    if (( $1 == UI_M_SEL )); then
        while [[ "$text" =~ $re ]]; do text="${text/"${BASH_REMATCH[0]}"/}"; done
        if [[ "$UI_ROUNDED" == true ]]; then
            # the key's own round ends would show inside the bar
            text=" $UI_PROMPT${text:2}"; text="${text//[$UI_CAP_L$UI_CAP_R]/ } "
            while (( ${#text} < UI_W )); do text+=" "; done
        else
            printf -v text '%-*s' "$UI_W" "$UI_PROMPT ${text:2}"
        fi
        _ui_pill "$text" "$UI_CHIP" text
    fi
    printf -v "$2" '%s' "$text"
}

# Scroll so the selected line shows (menus taller than the terminal). The last line,
# the prompt, always stays on screen.
_ui_menu_scroll() {
    local body=$(( ${#UI_M_LINES[@]} - 1 )) avail=$(( UI_M_ROWS - 1 )) i first=-1 last=-1
    if (( body <= avail || UI_M_SEL < 0 )); then UI_M_TOP=0; return; fi
    for i in "${!UI_M_KEYS[@]}"; do (( first < 0 )) && first=$i; last=$i; done
    if (( UI_M_SEL == first )); then UI_M_TOP=0
    elif (( UI_M_SEL <= UI_M_TOP )); then UI_M_TOP=$(( UI_M_SEL - 1 ))
    elif (( UI_M_SEL == last )); then UI_M_TOP=$(( body - avail ))
    fi
    (( UI_M_SEL > UI_M_TOP + avail - 2 )) && UI_M_TOP=$(( UI_M_SEL - avail + 2 ))
    (( UI_M_TOP > body - avail )) && UI_M_TOP=$(( body - avail ))
    (( UI_M_TOP < 0 )) && UI_M_TOP=0
    return 0
}

_ui_menu_paint() {
    local out="" line i body=$(( ${#UI_M_LINES[@]} - 1 )) end
    end=$(( UI_M_TOP + UI_M_ROWS - 1 ))
    (( end > body )) && end=$body
    for (( i = UI_M_TOP; i < end; i++ )); do
        _ui_menu_line "$i" line
        # a real picture whose top is scrolled away would cover the wrong lines
        [[ "$line" == *$'\0337'* ]] && (( i - UI_M_TOP < UI_PIC_ROWS )) && line="${line%%$'\0337'*}"
        out+="$line"$'\033[K\n'
    done
    out+="${UI_M_LINES[$body]}"
    (( end < body )) && out+="${UI_DIM}(more below)${COLOR_RESET} "
    # no line wrapping meanwhile: one entry must stay one row
    printf '\033[?7l\033[H%s\033[J\033[?7h' "$out"
}

# Move the highlight to line $1, repainting only what changed.
_ui_menu_move() {
    local old=$UI_M_SEL top=$UI_M_TOP was now
    (( $1 == old )) && return 0
    UI_M_SEL=$1
    _ui_menu_scroll
    if (( UI_M_TOP != top )); then _ui_menu_paint; return; fi
    _ui_menu_line "$old" was
    _ui_menu_line "$UI_M_SEL" now
    printf '\0337\033[?7l\033[%d;1H%s\033[K\033[%d;1H%s\033[K\033[?7h\0338' \
        $(( old - top + 1 )) "$was" $(( UI_M_SEL - top + 1 )) "$now"
}

# ui_draw FUNCTION [KEY]: draw a menu in one write over the old one (clearing first and
# printing line by line makes the screen blink). The highlight starts on the item last
# used in this menu, else on KEY, else on the first item.
ui_draw() {
    UI_M_ACTIVE=0
    if [[ ! -t 1 || "${TERM:-dumb}" == dumb ]]; then "$1"; return; fi
    local frame rows=0 cols=0 i want line
    read -r rows cols < <(stty size 2>/dev/null)
    (( ${cols:-0} > 0 )) || cols="$(tput cols 2>/dev/null || echo 80)"
    (( ${rows:-0} > 0 )) || rows=1000           # size unknown: never scroll
    # the x keeps trailing newlines, which $( ) would drop
    frame="$(COLUMNS=$cols; UI_BUFFERED=1; "$1"; printf x)"
    COLUMNS=$cols _ui_measure
    mapfile -t UI_M_LINES <<< "${frame%x}"
    UI_M_KEYS=(); UI_M_SEL=-1; UI_M_TOP=0; UI_M_ROWS=$rows; UI_M_FUNC="$1"
    want="${UI_MENU_LAST[$1]:-${2:-}}"
    for i in "${!UI_M_LINES[@]}"; do
        line="${UI_M_LINES[$i]}"
        [[ "$line" == $'\x1e'*$'\x1f'* ]] || continue
        line="${line#$'\x1e'}"
        UI_M_KEYS[$i]="${line%%$'\x1f'*}"
        UI_M_LINES[$i]="${line#*$'\x1f'}"
        if (( UI_M_SEL < 0 )) || [[ -n "$want" && "${UI_M_KEYS[$i],,}" == "${want,,}" ]]; then UI_M_SEL=$i; fi
    done
    (( UI_M_SEL >= 0 )) && UI_M_ACTIVE=1
    _ui_menu_scroll
    _ui_menu_paint
}

# ui_read_choice VAR: read one choice into VAR, without waiting for Enter. After
# ui_draw the arrows, Home and End move the highlight, Enter, Right and Space choose
# the highlighted item (VAR gets its key) and Left goes back like Esc. Item keys always
# work directly. Esc gives "ESC". When stdin is not a terminal a whole line is read,
# so scripts and tests can pipe choices in. Returns 1 at end of input.
ui_read_choice() {
    local _k _c _seq _i _n _nav=$UI_M_ACTIVE
    UI_M_ACTIVE=0
    if [[ ! -t 0 ]]; then
        IFS= read -r _k || return 1
        printf -v "$1" '%s' "$_k"
        return 0
    fi
    local -a _items=("${!UI_M_KEYS[@]}")
    while true; do
        IFS= read -rsn1 _k || return 1
        case "$_k" in
            $'\033')
                IFS= read -rsn1 -t 0.05 _c || { _k=ESC; break; }
                [[ "$_c" == '[' || "$_c" == 'O' ]] || continue
                _seq=""
                while IFS= read -rsn1 -t 0.05 _c; do
                    _seq+="$_c"
                    [[ "$_c" == [A-Za-z~] ]] && break
                done
                (( _nav )) || continue
                _n=${#_items[@]}
                for (( _i = 0; _i < _n; _i++ )); do (( _items[_i] == UI_M_SEL )) && break; done
                case "$_seq" in
                    A) _ui_menu_move "${_items[$(( (_i + _n - 1) % _n ))]}" ;;
                    B) _ui_menu_move "${_items[$(( (_i + 1) % _n ))]}" ;;
                    H|1~|7~|5~) _ui_menu_move "${_items[0]}" ;;
                    F|4~|8~|6~) _ui_menu_move "${_items[$(( _n - 1 ))]}" ;;
                    C) _k="${UI_M_KEYS[$UI_M_SEL],,}"; break ;;
                    D) _k=ESC; break ;;
                esac
                continue
                ;;
            ''|' ')
                (( _nav )) || { [[ -z "$_k" ]] && continue; break; }
                _k="${UI_M_KEYS[$UI_M_SEL],,}"; break
                ;;
            *) break ;;
        esac
    done
    if (( _nav )); then
        for _i in "${_items[@]}"; do
            [[ "${UI_M_KEYS[$_i],,}" == "${_k,,}" ]] && UI_MENU_LAST[$UI_M_FUNC]="$_k"
        done
    fi
    [[ "$_k" == ESC ]] || printf '%s' "$_k"
    printf '\n'
    printf -v "$1" '%s' "$_k"
}

# ui_pick VAR FUNCTION [KEY]: draw a one-off picker and read the choice.
ui_pick() {
    unset "UI_MENU_LAST[$2]"
    ui_draw "$2" "${3:-}"
    ui_read_choice "$1"
}

# ui_flash [SECONDS]: leave a message up for a moment, but stop as soon as a key is
# pressed. The key is not consumed, so it still does what it should.
ui_flash() {
    local i saved
    saved="$(stty -g 2>/dev/null)" || saved=""
    [[ -n "$saved" ]] && stty -icanon -echo min 1 time 0 2>/dev/null
    for (( i = 0; i < ${1:-1} * 20; i++ )); do
        IFS= read -rs -t 0 && break
        sleep 0.05
    done
    [[ -n "$saved" ]] && stty "$saved" 2>/dev/null
    return 0
}

# ui_ask VAR TEXT: prompt for a line of text into the variable named VAR.
# Leaves VAR empty at end of input.
ui_ask() {
    printf '  %s%s%s %s ' "$UI_ACCENT" "$UI_PROMPT" "$COLOR_RESET" "$2"
    IFS= read -r "$1" || printf -v "$1" '%s' ""
}

# ui_ask_secret VAR TEXT: like ui_ask, but nothing is echoed while typing (for
# secrets). Falls back to a plain read when stdin is not a terminal.
ui_ask_secret() {
    printf '  %s%s%s %s ' "$UI_ACCENT" "$UI_PROMPT" "$COLOR_RESET" "$2"
    if [[ -t 0 ]]; then
        IFS= read -rs "$1" || printf -v "$1" '%s' ""
        printf '\n'
    else
        IFS= read -r "$1" || printf -v "$1" '%s' ""
    fi
}

# Read one key into $1: UP DOWN LEFT RIGHT HOME END ENTER ESC OTHER, or the character.
# Returns 1 at end of input.
_ui_read_key() {
    local _uk _us="" _uc
    IFS= read -rsn1 _uk || return 1
    case "$_uk" in
        '') _uk=ENTER ;;
        $'\033')
            if IFS= read -rsn1 -t 0.05 _uc; then
                while IFS= read -rsn1 -t 0.05 _uc; do
                    _us+="$_uc"
                    [[ "$_uc" == [A-Za-z~] ]] && break
                done
                case "$_us" in
                    A) _uk=UP ;; B) _uk=DOWN ;; C) _uk=RIGHT ;; D) _uk=LEFT ;;
                    H|1~|7~) _uk=HOME ;; F|4~|8~) _uk=END ;;
                    *) _uk=OTHER ;;
                esac
            else
                _uk=ESC
            fi
            ;;
    esac
    printf -v "$1" '%s' "$_uk"
}

# Print the choices of ui_choose, which owns the variables used here.
_ui_choose_paint() {
    local i key label out="" sep="" eol=$'\033[K'
    (( dumb )) && eol=""
    for (( i = 0; i < count; i++ )); do
        key="${choices[$(( i * 2 ))]}"; label="${choices[$(( i * 2 + 1 ))]}"
        out+="$sep"
        if (( i != at )); then out+=" ${UI_ACCENT}${key}${COLOR_RESET} ${UI_DIM}${label}${COLOR_RESET} "
        elif [[ -n "$UI_CHIP" ]]; then _ui_pill " $key $label " "$UI_CHIP" label; out+="$label"
        else out+="[${key} ${label}]"; fi
        if (( stacked )); then sep="$eol"$'\n '; else sep=" "; fi
    done
    if (( dumb )); then
        (( painted )) && printf '\n'
        printf ' %s' "$out"
    else
        (( painted && stacked )) && printf '\033[%dA' $(( count - 1 ))
        printf '\r\033[?7l %s%s\033[?7h' "$out" "$eol"
    fi
    painted=1
}

# ui_choose VAR START KEY LABEL [KEY LABEL ...]: a row of choices on a terminal. The
# arrows, Home and End move the highlight (it starts on number START, from 0), Enter
# and Space take the highlighted one, and a choice's own key takes it directly. VAR
# gets the KEY; Esc gives "Esc". Other keys do nothing, unless there is a choice named
# "Enter": that one stands for any other key. Q and B also cancel when there is a choice
# named "Esc". Too wide a row becomes a list. Returns 1
# at end of input.
ui_choose() {
    local into="$1" at="$2" _k _i width=1 cols=0 stacked=0 painted=0 dumb=0 rest="" back=0
    shift 2
    local -a choices=("$@")
    local count=$(( $# / 2 ))
    [[ ! -t 1 || "${TERM:-dumb}" == dumb ]] && dumb=1
    read -r _ cols < <(stty size 2>/dev/null)
    (( ${cols:-0} > 0 )) || cols=80
    for (( _i = 0; _i < count; _i++ )); do
        width=$(( width + ${#choices[_i*2]} + ${#choices[_i*2+1]} + 4 ))
        [[ "${choices[$(( _i * 2 ))]}" == Enter ]] && rest=Enter
        [[ "${choices[$(( _i * 2 ))]}" == Esc ]] && back=1
    done
    (( width > cols )) && stacked=1
    while true; do
        _ui_choose_paint
        _ui_read_key _k || { printf '\n'; return 1; }
        case "$_k" in
            LEFT|UP)    (( at > 0 )) && at=$(( at - 1 )); continue ;;
            RIGHT|DOWN) (( at < count - 1 )) && at=$(( at + 1 )); continue ;;
            HOME)       at=0; continue ;;
            END)        at=$(( count - 1 )); continue ;;
            OTHER)      continue ;;
            ENTER|' ')  _k="${choices[$(( at * 2 ))]}"; break ;;
            ESC)        _k=Esc; break ;;
        esac
        for (( _i = 0; _i < count; _i++ )); do
            if [[ "${_k,,}" == "${choices[$(( _i * 2 ))],,}" ]]; then
                _k="${choices[$(( _i * 2 ))]}"; at=$_i
                _ui_choose_paint
                break 2
            fi
        done
        [[ -n "$rest" ]] && { _k="$rest"; break; }
        (( back )) && [[ "$_k" == [qQbB] ]] && { _k=Esc; break; }
    done
    printf '\n'
    printf -v "$into" '%s' "$_k"
}

# ui_confirm QUESTION [DEFAULT]: single-keypress yes/no. DEFAULT is y or n
# (n if omitted) and is what Enter picks; Esc means no. Sets REPLY to y or n and
# returns 0 for yes. Reads a whole line when stdin is not a terminal.
ui_confirm() {
    local question="$1" default="${2:-n}" hint key answer
    printf '\n  %s%s%s %s ' "$UI_ACCENT" "$UI_PROMPT" "$COLOR_RESET" "$question"

    if [[ -t 0 ]]; then
        printf '\n'
        ui_choose key "$([[ "$default" == y ]] && echo 0 || echo 1)" Y yes N no || key="$default"
        [[ "$key" == Y ]] && key=y
        if [[ "$key" == y ]]; then REPLY=y; else REPLY=n; fi
        [[ "$REPLY" == y ]]
        return
    fi

    [[ "$default" == y ]] && hint="Y/n" || hint="y/N"
    printf '%s[%s]%s ' "$UI_DIM" "$hint" "$COLOR_RESET"
    IFS= read -r key || key=""
    key="${key:0:1}"
    [[ -z "$key" ]] && key="$default"
    case "$key" in
        [yY]) answer=yes; REPLY=y ;;
        *)    answer=no;  REPLY=n ;;
    esac
    printf '%s%s%s\n' "$UI_DIM" "$answer" "$COLOR_RESET"
    [[ "$REPLY" == y ]]
}

# ui_pause [TEXT]: wait for any key (a line when stdin is not a terminal).
ui_pause() {
    local key
    printf '\n  %s%s%s ' "$UI_DIM" "${1:-Press any key to continue}" "$COLOR_RESET"
    if [[ -t 0 ]]; then
        IFS= read -rsn1 key || true
        if [[ "$key" == $'\033' ]]; then
            # Swallow the rest of an arrow/function-key sequence
            while IFS= read -rsn1 -t 0.05 key; do
                [[ "$key" == [A-Za-z~] ]] && break
            done
        fi
    else
        IFS= read -r key || true
    fi
    printf '\n'
}

# ui_pause_next KEY LABEL COMMAND [KEY LABEL COMMAND ...]: like ui_pause, but offers what
# makes sense next. COMMAND is a function name; it runs when its key is pressed.
ui_pause_next() {
    local key="" i line=""
    local -a a=("$@") row=()
    printf '\n'
    if [[ -t 0 ]]; then
        for (( i = 0; i + 2 < ${#a[@]}; i += 3 )); do row+=("${a[$i]}" "${a[$(( i + 1 ))]}"); done
        ui_choose key $(( ${#row[@]} / 2 )) "${row[@]}" Enter "continue" || key=""
    else
        for (( i = 0; i + 2 < ${#a[@]}; i += 3 )); do line+="[${a[$i]}] ${a[$(( i + 1 ))]}   "; done
        printf '  %s%sany other key to continue%s ' "$line" "$UI_DIM" "$COLOR_RESET"
        IFS= read -r key || true
        printf '\n'
    fi
    for (( i = 0; i + 2 < ${#a[@]}; i += 3 )); do
        if [[ -n "$key" && "${key,,}" == "${a[$i],,}" ]]; then "${a[$(( i + 2 ))]}"; return; fi
    done
}

return 0
