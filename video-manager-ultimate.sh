#!/usr/bin/env bash

################################################################################
#
#  VIDEO MANAGER ULTIMATE - BASH EDITION
#
#  A comprehensive video file management system for Linux/WSL
#  Modular architecture with clean separation of concerns
#
#  Author: Created for Eric's Video Management System
#  Version: 1.2.0
#  Date: 2025-12-23
#
#  Features:
#  - Interactive menu system with color-coded output
#  - Command-line argument support for automation
#  - Real-time verbose progress tracking
#  - Comprehensive logging with timestamps
#  - Duplicate detection (exact hash-based)
#  - Directory flattening with conflict resolution
#  - Bracket notation standardization
#  - Automatic subtitle generation (Whisper AI)
#  - Multi-drive catalog system
#  - Batch processing and workflows
#  - Undo/rollback functionality
#
################################################################################

# Require bash 4+ (associative arrays, ${var,,}, mapfile). Checked before
# loading any module, using only syntax that bash 3.2 can parse.
if [ -z "${BASH_VERSINFO:-}" ] || [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
    echo "ERROR: Video Manager requires bash 4.0 or newer (found ${BASH_VERSION:-unknown})." >&2
    if [ "$(uname -s)" = "Darwin" ]; then
        echo "macOS ships bash 3.2. Install a newer one with: brew install bash" >&2
        echo "Then make sure it comes first in your PATH." >&2
    fi
    exit 1
fi

# Get script directory for module loading (resolve symlinks)
SCRIPT_SOURCE="${BASH_SOURCE[0]}"
while [[ -L "$SCRIPT_SOURCE" ]]; do
    SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_SOURCE")" && pwd)"
    SCRIPT_SOURCE="$(readlink "$SCRIPT_SOURCE")"
    [[ "$SCRIPT_SOURCE" != /* ]] && SCRIPT_SOURCE="$SCRIPT_DIR/$SCRIPT_SOURCE"
done
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_SOURCE")" && pwd)"
LIB_DIR="$SCRIPT_DIR/lib"

# Load all modules in dependency order

# Core module must be loaded first (defines load_module helper)
if ! source "$LIB_DIR/core.sh"; then
    echo "ERROR: Failed to load core.sh" >&2
    exit 1
fi

# Load remaining modules using the helper function
load_module "platform.sh"
load_module "logging.sh"
load_module "config.sh"
load_module "utils.sh"
load_module "file-ops.sh"
load_module "duplicates.sh"
load_module "covers.sh"
load_module "movies.sh"
load_module "health.sh"
load_module "junk.sh"
load_module "photos.sh"
load_module "sort.sh"
load_module "music.sh"
load_module "plan.sh"
load_module "auto.sh"
load_module "organize.sh"
load_module "subtitles.sh"
load_module "catalog.sh"
load_module "batch.sh"
load_module "reddit.sh"
load_module "theme.sh"
load_module "browser.sh"
load_module "gallery.sh"
load_module "help.sh"
load_module "ui.sh"

# Initialize core module
init_core

# Detect operating system
detect_os

# Ensure terminal is in a good state (echo enabled)
stty echo 2>/dev/null || true

################################################################################
# COMMAND LINE INTERFACE
################################################################################

show_usage() {
    local me; me="$(basename "$0")"
    cat << EOF
${COLOR_BOLD}$SCRIPT_NAME v$SCRIPT_VERSION${COLOR_RESET}

${COLOR_BOLD}USAGE:${COLOR_RESET}
    $me [OPTIONS] [COMMAND] [DIRECTORY]

${COLOR_BOLD}OPTIONS:${COLOR_RESET}
    -h, --help              Show this help message
    -v, --version           Show version information
    -d, --dry-run           Enable dry run mode (no changes made)
    --verbose               Show every intermediate step per file
    -q, --quiet             Keep output minimal (the default)
    --include-online        Also read files that Dropbox or OneDrive keeps online only
                            (WSL). They are left out otherwise: reading downloads them
    -i, --interactive       Launch interactive menu (default if no command)

${COLOR_BOLD}SUBTITLE OPTIONS:${COLOR_RESET}
    --model <model>         Whisper model (tiny, base, small, medium, large[-v3], turbo, auto)
    --format <format>       Subtitle format (srt, vtt, txt, json)
    --language <lang>       Language code (en, es, fr, etc.) or 'auto'

${COLOR_BOLD}ADVANCED SUBTITLE OPTIONS:${COLOR_RESET}
    --gpu                   Enable GPU acceleration (CUDA)
    --parallel <N>          Parallel jobs (1-8, default: 2)
    --no-optimize           Disable batch optimization
    --edit                  Enable interactive editing mode
    --punctuation           Apply punctuation/capitalization fixes to cue text
    --no-punctuation        Disable automatic punctuation fixes (default)
    --backend <name>        auto (default), faster (whisper-ctranslate2) or whisper
    --prompt <text>         Names and words to expect, with commas between them
    --sensitive             For quiet videos: also listen for soft speech. Finds more
                            lines, but adds some wrong ones in noisy scenes (faster-whisper)
    --no-vad                Do not filter silence/music (faster-whisper)
    --batched               Batched decoding (faster-whisper; can be much faster on long files)
    --translate             Translate speech to English subtitles
    --lang-tag              Name files video.<lang>.srt (use with --language <code>)
    --no-tidy               Keep Whisper's own timing and repeated lines (SRT)
    --speaker-diarization   Label speakers (needs pyannote.audio and HF_TOKEN)
    --no-split-lines        Keep Whisper's own cue lengths (no 42x2 wrapping)
    --no-extract-audio      Pass the video straight to Whisper (skip ffmpeg step)

${COLOR_BOLD}RENAME OPTIONS:${COLOR_RESET}
    --pattern <name>        Naming pattern for rename (default: bracket)
                              bracket     "studio name.mp4" -> "[Studio] name.mp4"
                              title-case  "my_show.mp4"     -> "My Show.mp4"
                              snake_case  "My Show - 01.mp4" -> "my_show_01.mp4"
                              strip-junk  "Show.1080p.x264.mp4" -> "Show.mp4"
    --dates                 Also write dates in names as dd.mm.yyyy
                            (2024-03-05, 20240305 and 05-03-2024 -> 05.03.2024)
    --date-format <fmt>     Like --dates, in the format you choose:
                              yy.mm.dd    "26 11 03", "2026-11-03", "11.03.2026" -> 26.11.03
                              yyyy-mm-dd  "26 11 03" -> 2026-11-03
                              dd.mm.yyyy  "26 11 03" -> 03.11.2026
                            Two-digit years (00-39) are read year first;
                            a month over 12 marks mm.dd.yyyy (08.26.2015).
    --tidy                  Also tidy names after the studio tag: one spelling per
                            studio, dotted names to words, drop 1080p/x265/XXX/rq
                            and hash ids, drop stray dashes, collapse "Name 4023 Name"
                            drop a site name in front ("xvideos_studio_title")
                            and release tags at the end ("720p-Group", "[Group]")
    --studios <file>        Studio spellings for --tidy: lines of alias=Canonical
                            (default ~/.config/vmgr/studios.conf, plus built-ins)
    --date-first            Also move the date to just after the [Studio] tag:
                            "[Studio] Title (26.10.31)" -> "[Studio] 26.10.31 Title"

${COLOR_BOLD}JUNK OPTIONS:${COLOR_RESET}
    --junk-ext <list>       Extensions that count as junk, comma-separated
                            (default nfo,parts,url,lnk)
    --junk-partial          Also treat unfinished downloads (.!qB, .part ...) as junk
    --apply                 Move the junk to the trash (default is report only;
                            Undo restores; honors --dry-run)

${COLOR_BOLD}COVER OPTIONS:${COLOR_RESET}
    --cover-name <names>    Names that count as a cover, comma-separated
                            (default folder.jpg; e.g. folder.jpg,cover.jpg)
    --all-folders           Check every folder, not only those without subfolders
    --with-videos-only      Only check folders that directly contain a video
    --cover-case            Match the cover name case-sensitively
    --show-present          Also list the folders that already have a cover
    --cover-report <file>   Also write the missing folders to a file
    --make-covers           Create the missing covers: a frame from the folder's first
                            video, or folder.png converted (needs ffmpeg; honors --dry-run)
    --fetch-covers          Like --make-covers, but first look each folder name up on
                            ThePornDB and save folder.jpg (front) and 2.jpg (back).
                            Needs a token in ~/.config/vmgr/tpdb_token
    --choose                Ask which movie it is when a match is unclear (also for
                            movie-info, movie-rename and new-movie)
    --cover-position <pct>  Where in the video to take the frame, 1-99 (default 10)
    --cover-width <px>      Width of a created cover (default 640, 0 = original size)

${COLOR_BOLD}MUSIC OPTIONS:${COLOR_RESET}
    --music-pattern <p>     Where each file goes, with {albumartist} {artist} {album}
                            {title} {track} {disc} {year} {genre}; "/" starts a folder
                            (default "{albumartist}/{album}/{track} - {title}")
    --music-dest <dir>      Build the organized library here (default: the scanned folder)
    --apply                 Move the files (default is report only; honors --dry-run)

${COLOR_BOLD}OFFLINE PLANS (for a drive that keeps dropping):${COLOR_RESET}
    --no-hash               catalog: skip file hashes (much faster on a network drive; tags
                            and plans do not need them, only duplicate detection does)
    --probe-jobs <n>        catalog: read metadata of n files at once (default 8)
    --tasks <list>          What auto does after cataloging (default music)
    --wait <secs>           How long auto waits for the drive (default 0)
    --attempts <n>          Resume tries after a drop within one run (default 3)
    --plan-file <file>      Where a *-plan command writes its plan (default: a dated
                            file in ~/.video-manager-logs/plans)

${COLOR_BOLD}ORGANIZE OPTIONS:${COLOR_RESET}
    --organize-target <dir> Set default target folder for organize
    --organize-search <dir> Set default search path for organize

${COLOR_BOLD}COMMANDS:${COLOR_RESET}
    rename <dir>            Rename files (see --pattern; default bracket notation)
    flatten <dir>           Move all videos to top directory
    cleanup <dir>           Full cleanup (rename + spacing fixes)
    duplicates <dir>        Find duplicate files
    junk <dir>              Report leftover files (.nfo, .url, Thumbs.db ...);
                            with --apply, move them to the trash
    photos <dir>            Find JPG photos stored sideways, subfolders too; with
                            --apply, turn them (Undo puts the originals back).
                            --look also checks the pictures themselves, with a
                            model that runs on this computer
    sort <dir>              Sort new videos into folders you have: by star, then by
                            studio. --stars <dir> and --studios <dir> say where (the
                            menu remembers them); --apply moves, Undo puts back
    music <dir>             Organize audio files into Artist/Album folders from their
                            tags (report only; --apply moves, Undo restores)
    auto <dir>              Unattended pipeline for a drive that drops: resume pending
                            plans, wait for the drive, catalog, plan and apply the
                            --tasks (music,rename,flatten), catalog again. Exit 2 =
                            drive offline or work left pending; run again (cron) to resume
    music-plan <dir>        Plan the music reorganization from the catalog alone (the drive
                            may be offline); writes a plan file
    rename-plan <dir>       Plan the video rename (--pattern etc.) from the catalog
    flatten-plan <dir>      Plan flattening of the videos below <dir> from the catalog
    plan-apply <plan>       Carry out a plan once the drive is connected; run it again
                            after a drop to resume (--dry-run previews)
    covers <dir>            Report folders missing a cover image (folder.jpg);
                            with --make-covers, create them
    new-movie <path>        Get a downloaded video or folder ready: its own folder, the
                            right name, movie.nfo and covers (--subtitles adds
                            subtitles; --dry-run previews; Undo puts names back)
    movie-info <dir>        Save title, year, studio, cast ... from ThePornDB as
                            movie.nfo, for Jellyfin and Kodi (honors --dry-run)
    movie-rename <dir>      Rename movie folders to "Title (Year)" (preview only;
                            --apply renames, Undo restores)
    health <dir>            Report broken, cut-short, low-resolution and duplicate
                            videos, and missing covers, details and subtitles
    gallery <dir>           Build a poster wall: a web page with every cover, details,
                            search and filters (--open shows it; works offline)
    similar <dir>           List files with the same studio, date and title once
                            names are standardized (report only)
    subtitles <dir>         Generate subtitles for videos
    workflow-new <dir>      New collection setup workflow
    workflow-clean <dir>    Deep clean workflow
    batch                   Batch process multiple folders
    --organize              Organize files by subfolder names
    --undo-organize [id]    Undo a logged operation (default: the most recent)
    --list-undo             List available undo operations
    --empty-trash [DAYS]    Permanently delete files the tool moved to trash
                            (with DAYS, only batches at least that old)
    catalog <dir>           Scan a drive or folder into the catalog (incremental)
    catalog-list            List cataloged drives (online/offline, totals)
    catalog-search [term] [video|image|audio] [--min-size 1G] [--max-size 500M] [--newer 30d]
                [--older 1y] [--min-duration 10m] [--max-duration 2h]
                            Search the catalog, offline drives included
    catalog-duplicates [--all] [type]
                            Find duplicate files across all cataloged drives
                            (--all lists every group, not only the first 200)
    catalog-report [file]   Write a text report of the catalog
    catalog-export [file] [csv|json]
                            Export every catalog record for spreadsheets or scripts
    reddit <subreddit> <dir> [max]  Download images from a subreddit
                            (a,b,c = several, one folder each under <dir>)
    reddit-favorites [add|remove <names>]
                            Show or change your favourite subreddits
    reddit-update [dir] [max]  Get what is new in every favourite
                            (default folder ~/Pictures/reddit)
    reddit-setup            Guided setup of Reddit API credentials (galleries, full speed)

${COLOR_BOLD}REDDIT OPTIONS:${COLOR_RESET}
    --sort <sort>           Listing sort: hot, new, top, rising, controversial (default: hot)
    --time <window>         Time window for top/controversial: hour, day, week, month, year, all
    --again                 Also fetch files downloaded before and since deleted

${COLOR_BOLD}EXAMPLES:${COLOR_RESET}
    # Interactive menu
    $me

    # Rename files in directory
    $me rename /mnt/c/Users/Eric/Videos

    # Dry run before making changes
    $me --dry-run rename /mnt/c/Users/Eric/Videos

    # Find duplicates
    $me duplicates /mnt/c/Users/Eric/Videos

    # Generate subtitles (basic)
    $me --model base subtitles /mnt/c/Users/Eric/Videos

    # Generate with GPU and parallel processing
    $me --gpu --parallel 4 --model medium subtitles /mnt/c/Videos

    # Generate with speaker diarization
    $me --prompt "Names: Kubernetes, Grafana" --model small subtitles /mnt/c/Videos

    # Full workflow for new collection
    $me workflow-new /mnt/c/Users/Eric/Videos

    # Organize files by subfolder names
    $me --organize-target /path/to/folders --organize-search /path/to/search --organize

    # Undo last organize operation
    $me --undo-organize

    # List all available undo operations
    $me --list-undo

    # Catalog a drive, then search it even when the drive is unplugged
    $me catalog /mnt/d
    $me catalog-search "season 2" video

${COLOR_BOLD}SUPPORTED VIDEO FORMATS:${COLOR_RESET}
    mp4, mkv, avi, mov, wmv, flv, webm, m4v, mpg, mpeg, 3gp

${COLOR_BOLD}LOG FILES:${COLOR_RESET}
    Logs are stored in: $LOG_DIR

EOF
}

show_version() {
    echo "$SCRIPT_NAME v$SCRIPT_VERSION ($SCRIPT_DATE)"
}

# Parse command line arguments
parse_arguments() {
    local command=""
    local directory=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                show_usage
                exit 0
                ;;
            -v|--version)
                show_version
                exit 0
                ;;
            help)
                if [[ -z "${2:-}" ]]; then show_quick_help; exit 0; fi
                show_command_help "$2" && exit 0
                cli_unknown "$2"
                exit 1
                ;;
            -d|--dry-run)
                DRY_RUN=true
                log_info "Dry run mode enabled"
                shift
                ;;
            --verbose)
                VERBOSE=true
                shift
                ;;
            -q|--quiet)
                VERBOSE=false
                shift
                ;;
            --include-online)
                INCLUDE_ONLINE_ONLY=true
                log_warning "Online-only files are read too: they will be downloaded"
                shift
                ;;
            -i|--interactive)
                INTERACTIVE=true
                shift
                ;;
            --model)
                shift
                if [[ -n "$1" ]]; then
                    WHISPER_MODEL="$1"
                    log_info "Whisper model set to: $WHISPER_MODEL"
                    shift
                fi
                ;;
            --format)
                shift
                if [[ -n "$1" ]]; then
                    SUBTITLE_FORMAT="$1"
                    log_info "Subtitle format set to: $SUBTITLE_FORMAT"
                    shift
                fi
                ;;
            --language)
                shift
                if [[ -n "$1" ]]; then
                    SUBTITLE_LANGUAGE="$1"
                    log_info "Subtitle language set to: $SUBTITLE_LANGUAGE"
                    shift
                fi
                ;;
            --gpu)
                SUBTITLE_USE_GPU=true
                log_info "GPU acceleration enabled"
                shift
                ;;
            --parallel)
                shift
                if [[ -n "$1" && "$1" =~ ^[1-8]$ ]]; then
                    SUBTITLE_PARALLEL_JOBS="$1"
                    log_info "Parallel jobs set to: $SUBTITLE_PARALLEL_JOBS"
                    shift
                else
                    log_error "Invalid parallel jobs value. Must be 1-8"
                    exit 1
                fi
                ;;
            --no-optimize)
                SUBTITLE_OPTIMIZE_BATCH=false
                log_info "Batch optimization disabled"
                shift
                ;;
            --edit)
                SUBTITLE_INTERACTIVE_EDIT=true
                log_info "Interactive editing enabled"
                shift
                ;;
            --punctuation)
                SUBTITLE_AUTO_PUNCTUATION=true
                log_info "Auto-punctuation enabled"
                shift
                ;;
            --no-punctuation)
                SUBTITLE_AUTO_PUNCTUATION=false
                log_info "Auto-punctuation disabled"
                shift
                ;;
            --backend)
                shift
                if [[ "$1" =~ ^(auto|faster|whisper)$ ]]; then
                    SUBTITLE_BACKEND="$1"
                    log_info "Whisper backend set to: $SUBTITLE_BACKEND"
                    shift
                else
                    log_error "Invalid backend. Use auto, faster or whisper"
                    exit 1
                fi
                ;;
            --prompt)
                shift
                if [[ -n "$1" ]]; then
                    SUBTITLE_INITIAL_PROMPT="$1"
                    shift
                else
                    log_error "--prompt needs a text argument"
                    exit 1
                fi
                ;;
            --sensitive)
                SUBTITLE_SENSITIVE=true
                shift
                ;;
            --no-vad)
                SUBTITLE_VAD_FILTER=false
                shift
                ;;
            --batched)
                SUBTITLE_BATCHED=true
                shift
                ;;
            --translate)
                SUBTITLE_TRANSLATE=true
                shift
                ;;
            --lang-tag)
                SUBTITLE_LANG_TAG=true
                shift
                ;;
            --no-tidy)
                SUBTITLE_TIDY_TIMING=false
                shift
                ;;
            --speaker-diarization)
                SUBTITLE_SPEAKER_DIARIZATION=true
                shift
                ;;
            --no-split-lines)
                SUBTITLE_SPLIT_LINES=false
                shift
                ;;
            --no-extract-audio)
                SUBTITLE_EXTRACT_AUDIO=false
                shift
                ;;
            --pattern)
                shift
                if [[ -n "$1" ]] && rename_transform_for_pattern "$1" >/dev/null; then
                    RENAME_PATTERN="$1"
                    log_info "Rename pattern set to: $RENAME_PATTERN"
                    shift
                else
                    log_error "Invalid rename pattern '${1:-}'. Choose from: $RENAME_PATTERNS"
                    exit 1
                fi
                ;;
            --dates)
                NORMALIZE_DATES=true
                log_info "Dates in names will be written as ${DATE_FORMAT:-dd.mm.yyyy}"
                shift
                ;;
            --tidy)
                TIDY_NAMES=true
                log_info "Names will be tidied (studio spelling, dotted names, junk words)"
                shift
                ;;
            --studios)
                shift
                if [[ -n "${1:-}" ]]; then
                    STUDIO_ALIASES_FILE="$1"
                    shift
                else
                    log_error "--studios needs a file of alias=Canonical lines"
                    exit 1
                fi
                ;;
            --junk-ext)
                shift
                if [[ -n "${1:-}" ]]; then
                    JUNK_EXTENSIONS="$1"
                    shift
                else
                    log_error "--junk-ext needs a comma-separated list (e.g. nfo,url)"
                    exit 1
                fi
                ;;
            --junk-partial)
                JUNK_INCLUDE_PARTIAL=true
                shift
                ;;
            --stars|--studios)
                if [[ -z "${2:-}" ]]; then log_error "$1 needs a folder"; exit 1; fi
                if [[ "$1" == --stars ]]; then SORT_STARS="$(validate_directory "$2")" || exit 1
                else SORT_STUDIOS="$(validate_directory "$2")" || exit 1; fi
                shift 2
                ;;
            --look)
                PHOTO_LOOK=true
                shift
                ;;
            --apply)
                JUNK_APPLY=true
                shift
                ;;
            --cover-name)
                shift
                if [[ -n "${1:-}" ]]; then
                    COVER_FILENAMES="$1"
                    shift
                else
                    log_error "--cover-name needs a file name (e.g. folder.jpg)"
                    exit 1
                fi
                ;;
            --all-folders)
                COVER_LEAF_ONLY=false
                shift
                ;;
            --with-videos-only)
                COVER_REQUIRE_VIDEOS=true
                shift
                ;;
            --music-pattern)
                shift
                if [[ "${1:-}" == *"{"* ]]; then
                    MUSIC_PATTERN="$1"
                    shift
                else
                    log_error "--music-pattern needs a pattern such as '{artist}/{album}/{track} - {title}'"
                    exit 1
                fi
                ;;
            --probe-jobs)
                shift
                if [[ "${1:-}" =~ ^[1-9][0-9]*$ ]]; then CATALOG_PARALLEL="$1"; shift
                else log_error "--probe-jobs needs a number"; exit 1; fi
                ;;
            --no-hash)
                CATALOG_INCLUDE_HASH=false
                shift
                ;;
            --tasks)
                shift
                if [[ "${1:-}" =~ ^[a-z,]+$ ]]; then AUTO_TASKS="$1"; shift
                else log_error "--tasks needs a list such as music,rename,flatten"; exit 1; fi
                ;;
            --wait)
                shift
                if [[ "${1:-}" =~ ^[0-9]+$ ]]; then AUTO_WAIT="$1"; shift
                else log_error "--wait needs a number of seconds"; exit 1; fi
                ;;
            --attempts)
                shift
                if [[ "${1:-}" =~ ^[1-9][0-9]*$ ]]; then AUTO_ATTEMPTS="$1"; shift
                else log_error "--attempts needs a number"; exit 1; fi
                ;;
            --plan-file)
                shift
                if [[ -n "${1:-}" ]]; then
                    PLAN_FILE="$1"
                    shift
                else
                    log_error "--plan-file needs a file name"
                    exit 1
                fi
                ;;
            --music-dest)
                shift
                if [[ -n "${1:-}" ]]; then
                    MUSIC_DEST="$1"
                    shift
                else
                    log_error "--music-dest needs a folder"
                    exit 1
                fi
                ;;
            --cover-case)
                COVER_CASE_INSENSITIVE=false
                shift
                ;;
            --show-present)
                COVER_SHOW_PRESENT=true
                shift
                ;;
            --make-covers)
                COVER_MAKE=true
                shift
                ;;
            --fetch-covers)
                COVER_FETCH=true
                COVER_MAKE=true
                shift
                ;;
            --choose)
                TPDB_CHOOSE=true
                shift
                ;;
            --subtitles)
                MOVIE_SUBTITLES=true
                shift
                ;;
            --open)
                GALLERY_OPEN=true
                shift
                ;;
            --again)
                REDDIT_AGAIN=true
                shift
                ;;
            new-movie)
                command="new-movie"
                shift
                if [[ -n "$1" && "$1" != -* ]]; then directory="$1"; shift; fi
                ;;
            reddit-favorites)
                command="reddit-favorites"
                shift
                if [[ "$1" =~ ^(add|remove|list)$ ]]; then REDDIT_FAV_DO="$1"; shift; fi
                while [[ -n "$1" && "$1" != -* ]]; do REDDIT_FAV_NAMES+=" $1"; shift; done
                ;;
            reddit-update)
                command="reddit-update"
                shift
                if [[ -n "$1" && "$1" != -* && ! "$1" =~ ^[0-9]+$ ]]; then directory="$1"; shift; fi
                if [[ "$1" =~ ^[0-9]+$ ]]; then REDDIT_MAX_IMAGES="$1"; shift; fi
                ;;
            --cover-position)
                shift
                if [[ "${1:-}" =~ ^[0-9]+$ ]] && (( $1 >= 1 && $1 <= 99 )); then
                    COVER_FRAME_PERCENT="$1"
                    shift
                else
                    log_error "--cover-position needs a number from 1 to 99"
                    exit 1
                fi
                ;;
            --cover-width)
                shift
                if [[ "${1:-}" =~ ^[0-9]+$ ]]; then
                    COVER_WIDTH="$1"
                    shift
                else
                    log_error "--cover-width needs a number of pixels (0 = original size)"
                    exit 1
                fi
                ;;
            --cover-report)
                shift
                if [[ -n "${1:-}" ]]; then
                    COVER_REPORT_FILE="$1"
                    shift
                else
                    log_error "--cover-report needs a file path"
                    exit 1
                fi
                ;;
            --date-first)
                DATE_FIRST=true
                NORMALIZE_DATES=true
                log_info "Dates will be moved to just after the [Studio] tag"
                shift
                ;;
            --date-format)
                shift
                if [[ " $DATE_FORMATS " == *" ${1:-} "* ]]; then
                    DATE_FORMAT="$1"
                    NORMALIZE_DATES=true
                    log_info "Dates in names will be written as $DATE_FORMAT"
                    shift
                else
                    log_error "Invalid date format '${1:-}'. Choose from: $DATE_FORMATS"
                    exit 1
                fi
                ;;
            --organize)
                command="organize"
                shift
                ;;
            --organize-target)
                shift
                if [[ -n "$1" ]]; then
                    ORGANIZE_DEFAULT_TARGET="$1"
                    log_info "Organize target set to: $ORGANIZE_DEFAULT_TARGET"
                    shift
                fi
                ;;
            --organize-search)
                shift
                if [[ -n "$1" ]]; then
                    ORGANIZE_DEFAULT_SEARCH="$1"
                    log_info "Organize search path set to: $ORGANIZE_DEFAULT_SEARCH"
                    shift
                fi
                ;;
            --undo-organize)
                command="undo-organize"
                shift
                if [[ -n "$1" && "$1" != -* ]]; then
                    # Operation ID provided
                    directory="$1"
                    shift
                fi
                ;;
            --list-undo)
                command="list-undo"
                shift
                ;;
            --empty-trash)
                command="empty-trash"
                shift
                if [[ "$1" =~ ^[0-9]+$ ]]; then
                    TRASH_MIN_DAYS="$1"
                    shift
                fi
                ;;
            reddit-setup)
                command="reddit-setup"
                shift
                ;;
            catalog-list|catalog-duplicates)
                command="$1"
                shift
                if [[ "$command" == "catalog-duplicates" ]]; then
                    local _n
                    for _n in 1 2; do
                        if [[ "$1" == "--all" ]]; then CATALOG_CLI_ALL=true; shift
                        elif [[ "$1" =~ ^(video|image|audio)$ ]]; then CATALOG_CLI_TYPE="$1"; shift
                        fi
                    done
                fi
                ;;
            catalog-search)
                command="catalog-search"
                shift
                if [[ -n "$1" && "$1" != -* ]]; then CATALOG_CLI_TERM="$1"; shift; fi
                if [[ -n "$1" && "$1" =~ ^(all|video|image|audio)$ ]]; then CATALOG_CLI_TYPE="$1"; shift; fi
                # Range filters: --min-size 1G --max-size 500M --newer 30d --older 1y --min-duration 10m --max-duration 2h
                while [[ "$1" =~ ^--(min-size|max-size|newer|older|min-duration|max-duration)$ ]]; do
                    local _opt="$1" _val=""
                    shift
                    case "$_opt" in
                        --min-size)     _val="$(_catalog_parse_size "$1")"     && CATALOG_FILTER_MIN_SIZE="$_val" ;;
                        --max-size)     _val="$(_catalog_parse_size "$1")"     && CATALOG_FILTER_MAX_SIZE="$_val" ;;
                        --newer)        _val="$(_catalog_parse_age "$1")"      && CATALOG_FILTER_NEWER_DAYS="$_val" ;;
                        --older)        _val="$(_catalog_parse_age "$1")"      && CATALOG_FILTER_OLDER_DAYS="$_val" ;;
                        --min-duration) _val="$(_catalog_parse_duration "$1")" && CATALOG_FILTER_MIN_DURATION="$_val" ;;
                        --max-duration) _val="$(_catalog_parse_duration "$1")" && CATALOG_FILTER_MAX_DURATION="$_val" ;;
                    esac
                    if [[ -z "$_val" ]]; then
                        log_error "Invalid value for $_opt: ${1:-<missing>}"
                        exit 1
                    fi
                    shift
                done
                ;;
            catalog-report)
                command="catalog-report"
                shift
                if [[ -n "$1" && "$1" != -* ]]; then CATALOG_CLI_FILE="$1"; shift; fi
                ;;
            catalog-export)
                command="catalog-export"
                shift
                local _n
                for _n in 1 2; do
                    if [[ "$1" =~ ^(csv|json)$ ]]; then CATALOG_CLI_FORMAT="$1"; shift
                    elif [[ -n "$1" && "$1" != -* ]]; then CATALOG_CLI_FILE="$1"; shift
                    fi
                done
                ;;
            reddit)
                command="reddit"
                shift
                if [[ -n "$1" && "$1" != -* ]]; then
                    REDDIT_SUBREDDIT="$1"
                    shift
                fi
                if [[ -n "$1" && "$1" != -* ]]; then
                    directory="$1"
                    shift
                fi
                if [[ -n "$1" && "$1" =~ ^[0-9]+$ ]]; then
                    REDDIT_MAX_IMAGES="$1"
                    shift
                fi
                ;;
            --sort)
                shift
                if [[ -n "$1" ]]; then
                    if [[ ! "$1" =~ ^(hot|new|top|rising|controversial)$ ]]; then
                        log_error "Invalid --sort value: $1 (must be hot, new, top, rising, controversial)"
                        exit 1
                    fi
                    REDDIT_SORT="$1"
                    log_info "Reddit sort set to: $REDDIT_SORT"
                    shift
                fi
                ;;
            --time)
                shift
                if [[ -n "$1" ]]; then
                    if [[ ! "$1" =~ ^(hour|day|week|month|year|all)$ ]]; then
                        log_error "Invalid --time value: $1 (must be hour, day, week, month, year, all)"
                        exit 1
                    fi
                    REDDIT_TIME="$1"
                    log_info "Reddit time window set to: $REDDIT_TIME"
                    shift
                fi
                ;;
            rename|flatten|cleanup|duplicates|similar|covers|movie-info|movie-rename|health|gallery|junk|photos|sort|music|music-plan|rename-plan|flatten-plan|plan-apply|auto|subtitles|workflow-new|workflow-clean|batch|catalog)
                command="$1"
                shift
                if [[ -n "$1" && "$1" != -* ]]; then
                    directory="$1"
                    shift
                fi
                ;;
            *)
                # a folder on its own opens the menu with it chosen
                if [[ -z "$command" && "$1" != -* && -d "$(convert_to_wsl_path "$1")" ]]; then
                    TARGET_FOLDER="$(validate_directory "$1")" || exit 1
                    TARGET_FOLDER="$(cd "$TARGET_FOLDER" && pwd)" || exit 1
                    shift
                    continue
                fi
                # The folder may also come after the options: covers --make-covers <folder>.
                # Only for commands that take one: a stray word after --empty-trash or
                # --undo-organize must stop them, not be ignored
                if [[ -z "$directory" && "$1" != -* ]]; then
                    case "$command" in
                        rename|flatten|cleanup|duplicates|similar|covers|movie-info|movie-rename|health|gallery|junk|photos|sort|music|music-plan|rename-plan|flatten-plan|plan-apply|auto|subtitles|workflow-new|workflow-clean|catalog|new-movie)
                            directory="$1"
                            shift
                            continue
                            ;;
                    esac
                fi
                cli_unknown "$1"
                exit 1
                ;;
        esac
    done

    # If no command specified, launch interactive menu
    if [[ -z "$command" ]]; then
        INTERACTIVE=true
        return 0
    fi

    # Validate directory for commands that need it
    if [[ "$command" != "batch" && "$command" != "list-undo" && "$command" != "empty-trash" && "$command" != "reddit-setup" && "$command" != "auto" && "$command" != "music-plan" && "$command" != "rename-plan" && "$command" != "flatten-plan" && "$command" != "plan-apply" && "$command" != "catalog-list" && "$command" != "catalog-search" && "$command" != "catalog-duplicates" && "$command" != "catalog-report" && "$command" != "catalog-export" && "$command" != "undo-organize" && "$command" != "organize" && "$command" != "reddit" && "$command" != "new-movie" && "$command" != "reddit-favorites" && "$command" != "reddit-update" ]]; then
        # The read-only reports default to the current folder; changing files
        # (junk --apply) always needs an explicit directory.
        if [[ -z "$directory" ]] && { [[ "$command" == "covers" ]] || [[ "$command" == "photos" && "${JUNK_APPLY:-false}" != true ]] || [[ "$command" == "junk" && "${JUNK_APPLY:-false}" != true ]] || [[ "$command" == "music" && "${JUNK_APPLY:-false}" != true ]]; }; then
            directory="."
            log_info "No directory given, using the current folder: $PWD"
        fi

        if [[ -z "$directory" ]]; then
            log_error "No directory specified for command: $command"
            echo "Usage: $(basename "$0") $command <directory>   (see $(basename "$0") help $command)" >&2
            exit 1
        fi

        directory=$(validate_directory "$directory")
        if [[ $? -ne 0 ]]; then
            exit 1
        fi
    fi

    # Offline plans: the folder (or plan file) is checked by the command itself, because
    # the drive may not be connected
    if [[ "$command" == auto && -z "$directory" ]]; then
        log_error "No directory specified: $(basename "$0") auto <directory>"
        exit 1
    fi
    if [[ "$command" == music-plan || "$command" == rename-plan || "$command" == flatten-plan || "$command" == plan-apply ]]; then
        if [[ -z "$directory" ]]; then
            log_error "No ${command/-plan/ folder} specified: $(basename "$0") $command <$([[ "$command" == plan-apply ]] && echo plan-file || echo directory)>"
            exit 1
        fi
        if [[ "$command" != plan-apply && -z "${PLAN_FILE:-}" ]]; then
            PLAN_FILE="$HOME/.video-manager-logs/plans/${command%-plan}-$(date +%Y%m%d-%H%M%S).plan"
        fi
    fi

    # Execute command
    INTERACTIVE=false
    case "$command" in
        rename)
            start_operation "Rename Files (${RENAME_PATTERN:-bracket})"
            rename_files_in_directory "$directory" "$DRY_RUN"
            end_operation
            ;;
        flatten)
            start_operation "Flatten Directory"
            flatten_directory "$directory" "$DRY_RUN"
            end_operation
            ;;
        cleanup)
            workflow_deep_clean "$directory"
            ;;
        duplicates)
            start_operation "Find Duplicates"
            find_duplicates "$directory" "report"
            end_operation
            ;;
        junk)
            start_operation "Clean Junk Files"
            clean_junk "$directory" "${JUNK_APPLY:-false}"
            end_operation
            ;;
        sort)
            local sort_rc=0
            start_operation "Sort New Videos"
            # given folders count alone; otherwise the ones chosen in the menu
            [[ -n "${SORT_STARS:-}${SORT_STUDIOS:-}" ]] || { SORT_STARS="$(ui_pref sort_stars)"; SORT_STUDIOS="$(ui_pref sort_studios)"; }
            sort_incoming "$directory" "${SORT_STARS:-}" "${SORT_STUDIOS:-}" "${JUNK_APPLY:-false}" || sort_rc=$?
            end_operation
            (( sort_rc == 0 )) || exit "$sort_rc"
            ;;
        photos)
            local photos_rc=0
            start_operation "Sideways Photos"
            turn_sideways_photos "$directory" "${JUNK_APPLY:-false}" true false "${PHOTO_LOOK:-false}" || photos_rc=$?
            end_operation
            (( photos_rc == 0 )) || exit "$photos_rc"
            ;;
        auto)
            start_operation "Auto: $(basename "$directory")"
            auto_run "$directory"
            auto_rc=$?
            end_operation
            exit $auto_rc
            ;;
        music-plan)
            start_operation "Plan Music (from catalog)"
            music_plan "$directory" "$PLAN_FILE"
            end_operation
            ;;
        rename-plan)
            start_operation "Plan Rename (from catalog)"
            plan_video_rename "$directory" "$PLAN_FILE"
            end_operation
            ;;
        flatten-plan)
            start_operation "Plan Flatten (from catalog)"
            plan_video_flatten "$directory" "$PLAN_FILE"
            end_operation
            ;;
        plan-apply)
            start_operation "Apply Plan"
            plan_apply "$directory"
            plan_rc=$?
            end_operation
            exit $plan_rc
            ;;
        music)
            start_operation "Organize Music"
            music_organize "$directory" "${JUNK_APPLY:-false}"
            end_operation
            ;;
        covers)
            start_operation "Check Cover Art"
            check_cover_art "$directory"
            end_operation
            ;;
        movie-info)
            start_operation "Save Movie Details"
            movie_details "$directory"
            end_operation
            ;;
        movie-rename)
            start_operation "Rename Movies"
            movie_rename "$directory" "${JUNK_APPLY:-false}"
            [[ "${JUNK_APPLY:-false}" == true ]] || DRY_RUN=true   # the summary says "to rename"
            end_operation
            ;;
        new-movie)
            if [[ -z "$directory" || ! -e "$directory" ]]; then
                log_error "Usage: vmgr new-movie <video or folder> [--subtitles] [--choose]"
                exit 1
            fi
            start_operation "New Movie"
            movie_new "$directory"
            end_operation
            ;;
        health)
            start_operation "Library Health"
            library_health "$directory"
            end_operation
            ;;
        gallery)
            start_operation "Poster Wall"
            library_gallery "$directory"
            end_operation
            [[ "${GALLERY_OPEN:-false}" == true ]] && gallery_open
            ;;
        reddit-favorites)
            if [[ "${REDDIT_FAV_DO:-list}" != list && -n "${REDDIT_FAV_NAMES:-}" ]]; then
                reddit_favorites_edit "$REDDIT_FAV_DO" "$REDDIT_FAV_NAMES"
            elif [[ -n "$(reddit_favorites_list)" ]]; then
                reddit_favorites_list
            else
                log_info "No favourites yet. Add some with: vmgr reddit-favorites add EarthPorn,CityPorn"
            fi
            ;;
        reddit-update)
            start_operation "Reddit: Update Favourites"
            reddit_update_favorites "$directory" "${REDDIT_MAX_IMAGES:-200}"
            end_operation
            ;;
        similar)
            start_operation "Find Same-Name Files"
            find_similar_names "$directory"
            end_operation
            ;;
        subtitles)
            start_operation "Generate Subtitles"
            SUBTITLE_CARD_FOLLOWS=true generate_subtitles_in_directory "$directory" "$WHISPER_MODEL" "$SUBTITLE_FORMAT" "$SUBTITLE_LANGUAGE" "$DRY_RUN"
            end_operation
            ;;
        workflow-new)
            workflow_new_collection "$directory"
            ;;
        workflow-clean)
            workflow_deep_clean "$directory"
            ;;
        batch)
            batch_rename_interactive
            ;;
        organize)
            organize_by_subfolder_names "$ORGANIZE_DEFAULT_TARGET" "$ORGANIZE_DEFAULT_SEARCH"
            ;;
        undo-organize)
            undo_organize_operation "$directory"
            ;;
        list-undo)
            list_undo_operations
            ;;
        empty-trash)
            empty_trash "${TRASH_MIN_DAYS:-0}"
            ;;
        reddit-setup)
            reddit_setup_interactive
            ;;
        catalog)
            start_operation "Catalog: $(basename "$directory")"
            catalog_drive "$directory" true
            end_operation
            ;;
        catalog-list)
            list_cataloged_drives
            ;;
        catalog-search)
            if [[ -z "${CATALOG_CLI_TERM:-}" && -z "${CATALOG_FILTER_MIN_SIZE:-}${CATALOG_FILTER_MAX_SIZE:-}${CATALOG_FILTER_NEWER_DAYS:-}${CATALOG_FILTER_OLDER_DAYS:-}${CATALOG_FILTER_MIN_DURATION:-}${CATALOG_FILTER_MAX_DURATION:-}" ]]; then
                log_error "Usage: vmgr catalog-search <term> [video|image|audio] [--min-size 1G] [--max-size 500M] [--newer 30d] [--older 1y] [--min-duration 10m] [--max-duration 2h]"
                exit 1
            fi
            search_catalog "$CATALOG_CLI_TERM" "${CATALOG_CLI_TYPE:-all}"
            ;;
        catalog-duplicates)
            show_duplicates_report "${CATALOG_CLI_TYPE:-all}" "$([[ "${CATALOG_CLI_ALL:-false}" == true ]] && echo 0 || echo "$DUPLICATE_REPORT_GROUPS")"
            ;;
        catalog-report)
            catalog_export_report "${CATALOG_CLI_FILE:-}"
            ;;
        catalog-export)
            catalog_export_data "${CATALOG_CLI_FORMAT:-}" "${CATALOG_CLI_FILE:-}"
            ;;
        reddit)
            if [[ -z "$REDDIT_SUBREDDIT" || -z "$directory" ]]; then
                log_error "Usage: vmgr reddit <subreddit> <output_dir> [max_images]"
                exit 1
            fi
            start_operation "Reddit Image Download"
            if [[ "$REDDIT_SUBREDDIT" == *,* ]]; then
                # reddit a,b,c <dir>: one folder per subreddit under <dir>
                download_subreddits_batch "$directory" "${REDDIT_MAX_IMAGES:-200}" "$REDDIT_SUBREDDIT" "${REDDIT_SORT:-hot}" "${REDDIT_TIME:-}"
            else
                download_subreddit_images "$REDDIT_SUBREDDIT" "$directory" "${REDDIT_MAX_IMAGES:-200}" "${REDDIT_SORT:-hot}" "${REDDIT_TIME:-}"
            fi
            end_operation
            ;;
    esac
}

################################################################################
# MAIN EXECUTION
################################################################################

# Startup checks
startup_check() {
    local first_run=false

    # Check if this is first run (no log directory exists)
    if [[ ! -d "$LOG_DIR" ]]; then
        first_run=true
    fi

    # Show welcome banner on first run
    if [[ "$first_run" == true ]]; then
        clear
        echo -e "${COLOR_BOLD}${COLOR_BRIGHT_CYAN}╔═══════════════════════════════════════════════════════════════╗${COLOR_RESET}"
        echo -e "${COLOR_BOLD}${COLOR_BRIGHT_CYAN}║${COLOR_RESET}               ${COLOR_BOLD}${COLOR_BRIGHT_YELLOW}WELCOME TO VIDEO MANAGER ULTIMATE${COLOR_RESET}               ${COLOR_BOLD}${COLOR_BRIGHT_CYAN}║${COLOR_RESET}"
        echo -e "${COLOR_BOLD}${COLOR_BRIGHT_CYAN}╚═══════════════════════════════════════════════════════════════╝${COLOR_RESET}"
        echo ""
        echo -e "${COLOR_WHITE}First-time setup detected!${COLOR_RESET}"
        echo ""
        echo -e "${COLOR_CYAN}${SYMBOL_INFO}${COLOR_RESET} Platform detected: ${COLOR_BRIGHT_CYAN}$OS_TYPE${COLOR_RESET}"
        echo ""
    fi

    # Check dependencies
    check_dependencies

    # Show tip on first run
    if [[ "$first_run" == true ]]; then
        echo ""
        echo -e "${COLOR_YELLOW}${SYMBOL_STAR} Quick Tips:${COLOR_RESET}"
        echo -e "  ${COLOR_CYAN}${SYMBOL_ARROW}${COLOR_RESET} Try ${COLOR_WHITE}Dry Run${COLOR_RESET} mode first to preview changes"
        echo -e "  ${COLOR_CYAN}${SYMBOL_ARROW}${COLOR_RESET} Check ${COLOR_WHITE}System Information${COLOR_RESET} in Utilities menu"
        echo -e "  ${COLOR_CYAN}${SYMBOL_ARROW}${COLOR_RESET} View ${COLOR_WHITE}docs/CROSS-PLATFORM.md${COLOR_RESET} for setup help"
        echo ""
        read -p "Press Enter to continue..."
    fi
}

main() {
    # Run startup checks
    startup_check

    # Initialize logging
    init_logging

    # Load the default profile, if one has been saved, before the arguments: commands
    # run while arguments are parsed, and flags must win over saved settings
    local _default_cfg="${CONFIG_FILE%.conf}-default.conf"
    if [[ -f "$_default_cfg" ]]; then
        load_config "default" >/dev/null
    fi

    # Parse arguments
    if [[ $# -eq 0 ]]; then
        INTERACTIVE=true
    else
        parse_arguments "$@"
    fi

    # Launch interactive menu if needed
    if [[ "$INTERACTIVE" == true ]]; then
        interactive_menu
    fi
}

# Run main function
main "$@"
