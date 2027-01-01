#!/bin/bash

################################################################################
#
# VIDEO MANAGER ULTIMATE - HELP MODULE
#
#   ui_help           the ? screen of a menu
#   show_quick_help   "vmgr help": the few commands most people need
#   show_command_help "vmgr help <command>": one command and its options
#   cli_unknown       a short answer to a mistyped command or option
#
# The command list comes from show_usage, so there is only one place to keep up to date.
#
# Dependencies: core.sh, theme.sh; show_usage (video-manager-ultimate.sh)
# Module: help.sh
#
################################################################################

# ── In the menus ─────────────────────────────────────────────────────────────

# What a menu is for, in a few lines. Args: $1 the menu's function
_help_topic() {
    case "$1" in
        show_main_menu) cat <<'TXT'
Pick what you want to do; vmgr then asks for the folder.

New here? Try these three:
  L then 4   Library health: lists problems, changes nothing
  1 then 1   Rename files: shows the new names before it asks
  F          Choose the folder to work in, for every screen

Not sure? Turn on Dry run (D) to only see what would happen. U puts the last
change back.
TXT
        ;;
        show_single_operations_menu) cat <<'TXT'
Change the names and places of the videos in one folder.

  Rename Files      "studio name.mp4" becomes "[Studio] name.mp4". R changes
                    the pattern, the dates and the tidying.
  Flatten           Moves videos out of subfolders into the folder itself.
  Full Cleanup      Renames, then lists duplicates.

You see the new names first, and nothing happens until you say yes.
Only videos directly in the folder are renamed, not those in subfolders.
TXT
        ;;
        show_rename_options_menu) cat <<'TXT'
How Rename Files writes names. The example at the bottom changes as you choose.

  Naming pattern    Press 1 to go through the patterns.
  Dates             Write every date in a name the same way.
  Tidy names        One spelling per studio, and no 1080p, x265 or stray dots.
TXT
        ;;
        show_duplicate_menu) cat <<'TXT'
Finds files with exactly the same contents, whatever their names.

Start with 1: it only lists them. 2 keeps one of each and moves the others to
a hidden trash folder, so Undo brings them back.
The same movie in two qualities is not a duplicate here.
TXT
        ;;
        show_covers_menu) cat <<'TXT'
Players such as Jellyfin show the picture called folder.jpg in a movie's folder.
1 lists the folders without one and offers to create them.

With F on, covers are looked up on ThePornDB by folder name. When it is not sure,
it asks which movie it is; S skips. Without a match a frame of the video is used.
TXT
        ;;
        show_movies_menu) cat <<'TXT'
For a library with one folder per movie.

  Get new movies ready   Its own folder, the right name, details and covers.
  Library health         Broken, cut short, low resolution, missing covers.
                         Reads every video, so allow a few minutes.
  Fix what it found      Goes through those videos: play, replace or trash them.
  Poster wall            Every cover on one web page, with search.
  My library folder      Shows its totals on the main menu.
TXT
        ;;
        show_health_menu|show_health_list|show_health_video) cat <<'TXT'
The videos the last Library health check had doubts about. Pick a kind, then a
video. Each one is checked again when you open it.

  Unfinished Parts of the file are still blank. Let the download finish first.
  Trash      A hidden folder on the same drive. U on the main menu undoes it.
  Replace    Your new file moves here under the old name, and the old one goes
             to the trash. The cover, details and subtitles stay.
  Copies     Compared from start to end before one goes to the trash.
  Keep       Nothing happens to the video; it only leaves this list.
TXT
        ;;
        show_junk_menu) cat <<'TXT'
Finds what downloads leave behind: .nfo, .url, .lnk, Thumbs.db ...

1 only lists it. 2 moves it to the trash, and Undo brings it back.
Details that Jellyfin and Kodi use (movie.nfo) are left alone.
TXT
        ;;
        show_catalog_menu) cat <<'TXT'
Remembers what is on each drive, so you can search it while it is unplugged.

Scan each drive once with 1. A later scan only reads what changed.
Then 3 searches every drive, and 4 finds the same file on two of them.
TXT
        ;;
        show_subtitle_menu) cat <<'TXT'
Writes subtitles by listening to the video, on your own computer (Whisper).

1 does a folder. Model "small" is the best choice without a graphics card; "base"
is quicker but misses more. With an NVIDIA card, turn on GPU in Advanced Settings.
TXT
        ;;
        show_music_menu) cat <<'TXT'
Sorts audio files into Artist/Album folders by their tags. 1 only shows where each
file would go; 2 moves them.

Plans are for a drive that keeps dropping: plan from the catalog while it is away,
then apply the plan when it is back. A plan that stops halfway can be resumed.
TXT
        ;;
        show_utilities_menu) cat <<'TXT'
  Organize by Subfolder Names   Moves videos into the folder whose name they carry.
  Undo Last Operation           Also U on the main menu.
  Empty Trash                   Really deletes. Undo cannot bring those files back.
TXT
        ;;
        show_settings_menu) cat <<'TXT'
Settings last until you quit. Save them as a profile called "default" (6) to have
them every time.

  Dry run             Shows what would happen and changes nothing.
  Read online-only    Off: files that Dropbox or OneDrive keeps online are left
                      out, because reading them downloads them.
  Granular Controls   Ask for every file, or only work on files of a certain
                      size, age or name. Undo is switched on and off here.
TXT
        ;;
        *) echo "Choose an item with its key, or with the arrows and Enter." ;;
    esac
}

# The ? screen. Args: $1 the function of the menu it was asked from
ui_help() {
    show_header
    ui_title "HELP"
    local line
    while IFS= read -r line; do printf '  %s\n' "$line"; done < <(_help_topic "$1")
    echo ""
    ui_section "Keys, everywhere"
    ui_kv "Arrows and Enter" "Move and choose"
    ui_kv "A letter or number" "Choose that item at once"
    ui_kv "Esc or Left" "Go back"
    ui_pause "Press any key to go back"
}

# ── On the command line ──────────────────────────────────────────────────────

_help_me() { basename "$0"; }

show_quick_help() {
    local me; me="$(_help_me)"
    cat <<EOT
${COLOR_BOLD}$SCRIPT_NAME v$SCRIPT_VERSION${COLOR_RESET}

${COLOR_BOLD}START HERE${COLOR_RESET}
    $me                            Open the menu
    $me <folder>                   Open the menu with that folder chosen

${COLOR_BOLD}LOOK, CHANGE NOTHING${COLOR_RESET}
    $me health <folder>            Broken, cut-short and low-resolution videos, missing covers
    $me duplicates <folder>        Files with the same contents
    $me --dry-run rename <folder>  The new names, without renaming

${COLOR_BOLD}MAKE CHANGES${COLOR_RESET}
    $me rename <folder>            "studio name.mp4" -> "[Studio] name.mp4"
    $me new-movie <video>          Folder, name, details and covers for a download
    $me covers --make-covers <folder>  Create the missing folder.jpg files
    $me --undo-organize            Put the last change back

${COLOR_BOLD}MORE${COLOR_RESET}
    $me help <command>             One command and its options, e.g. $me help rename
    $me --help                     Everything
EOT
}

_help_usage_text() { show_usage | sed $'s/\033\\[[0-9;]*m//g'; }

# Every command (or every option with $1 = options), one per line
_help_words() {
    if [[ "${1:-}" == options ]]; then
        _help_usage_text | sed -n '/^COMMANDS:/q; s/^    \(-[a-z], \)\{0,1\}\(--[a-z-]*\).*/\2/p'
    else
        _help_usage_text | sed -n '/^COMMANDS:/,/^$/ s/^    \([a-z][a-z-]*\).*/\1/p'
    fi
}

# Print the entries of the usage text that $1 (an extended regex) matches, each with the
# lines that belong to it
_help_entries() {
    _help_usage_text | awk -v re="^    ($1)([ ,]|\$)" '
        /^COMMANDS:/ { on = 1 } /^[A-Z]/ && !/^COMMANDS:/ { on = 0 }
        /^    [^ ]/ { show = on && $0 ~ re } /^$/ { show = 0 } show'
}

_help_section() {
    _help_usage_text | awk -v name="$1" 'index($0, name) == 1 { on = 1 } /^$/ { on = 0 } on'
}

# Args: $1 command. Returns 1 when there is no such command.
show_command_help() {
    local cmd="$1" text section
    text="$(_help_entries "$cmd")"
    [[ -n "$text" ]] || return 1
    printf '%s\n%s\n' "${COLOR_BOLD}${cmd}${COLOR_RESET}" "$text"
    local -a sections=()
    case "$cmd" in
        rename|cleanup|rename-plan)         sections=("RENAME OPTIONS") ;;
        subtitles)                          sections=("SUBTITLE OPTIONS" "ADVANCED SUBTITLE OPTIONS") ;;
        junk)                               sections=("JUNK OPTIONS") ;;
        covers|movie-*|new-movie)           sections=("COVER OPTIONS") ;;
        music|music-plan)                   sections=("MUSIC OPTIONS") ;;
        auto|plan-apply|flatten-plan|catalog) sections=("OFFLINE PLANS") ;;
        reddit|reddit-*)                    sections=("REDDIT OPTIONS") ;;
    esac
    for section in "${sections[@]}"; do printf '\n'; _help_section "$section"; done
    printf '\nAdd --dry-run to see what would happen without changing anything.\n'
}

# How many letters differ between $1 and $2 (Levenshtein), into the variable named $3
_help_distance() {
    local _a="$1" _b="$2" _i _j _c _d _left _up
    local -a _row=()
    for (( _j = 0; _j <= ${#_b}; _j++ )); do _row[$_j]=$_j; done
    for (( _i = 1; _i <= ${#_a}; _i++ )); do
        _d=${_row[0]}; _row[0]=$_i
        for (( _j = 1; _j <= ${#_b}; _j++ )); do
            _up=${_row[$_j]}; _left=${_row[$(( _j - 1 ))]}
            _c=$(( _d + 1 ))
            [[ "${_a:$(( _i - 1 )):1}" == "${_b:$(( _j - 1 )):1}" ]] && _c=$_d
            (( _up + 1 < _c )) && _c=$(( _up + 1 ))
            (( _left + 1 < _c )) && _c=$(( _left + 1 ))
            _d=$_up; _row[$_j]=$_c
        done
    done
    printf -v "$3" '%s' "${_row[${#_b}]}"
}

# The command or option that $1 was probably meant to be; prints nothing when unsure
_help_guess() {
    local typed="${1,,}" word best="" n least=99
    case "$typed" in
        dupes|dups|dedupe|dedup) echo duplicates; return ;;
        subs|subtitle|sub)       echo subtitles; return ;;
        undo)                    echo --undo-organize; return ;;
        trash|empty-trash)       echo --empty-trash; return ;;
        organize|organise)       echo --organize; return ;;
        clean)                   echo cleanup; return ;;
        check|scan|broken)       echo health; return ;;
        search|find)             echo catalog-search; return ;;
        wall|posters|poster)     echo gallery; return ;;
        preview|--preview)       echo --dry-run; return ;;
    esac
    while IFS= read -r word; do
        [[ -n "$word" ]] || continue
        _help_distance "$typed" "$word" n
        (( n < least )) && { least=$n; best="$word"; }
    done < <(if [[ "$typed" == -* ]]; then _help_words options; else _help_words; fi)
    # a third of the letters may be wrong, and at least one
    (( least <= (${#typed} + 2) / 3 && least < ${#typed} )) && echo "$best"
    return 0
}

# Say what was wrong with $1, in a few lines instead of the whole manual
cli_unknown() {
    local me guess; me="$(_help_me)"
    if [[ "$1" == -* ]]; then log_error "Unknown option: $1"
    elif [[ "$1" == */* || "$1" == *\\* || "$1" == '~'* ]]; then
        validate_directory "$1" >/dev/null && log_error "One folder at a time, please. This one is too many: $1"
        return 0
    else log_error "Unknown command: $1"; fi
    guess="$(_help_guess "$1")"
    [[ -n "$guess" ]] && echo "  Did you mean: $me $guess" >&2
    echo "  See '$me help' for the usual commands, '$me --help' for all of them." >&2
}

# Module loaded successfully
return 0
