# Commands and configuration

[Back to the README](../README.md)

## Command Reference

### File Operations
```console
# Rename with bracket notation
./video-manager-ultimate.sh rename /path

# Rename with another naming pattern: bracket (default), title-case,
# snake_case or strip-junk (drops tags like 1080p, x264, WEB-DL)
./video-manager-ultimate.sh --pattern strip-junk rename /path

# (All rename options can also be set in the menu: File Operations > R)

# Also write dates in names as dd.mm.yyyy (2024-03-05, 20240305, 05-03-2024 -> 05.03.2024)
./video-manager-ultimate.sh --dates rename /path

# Choose the date format: yy.mm.dd, yyyy-mm-dd or dd.mm.yyyy
# ("26 11 03", "2026-11-03" and "11.03.2026" -> 26.11.03 with yy.mm.dd)
./video-manager-ultimate.sh --date-format yy.mm.dd rename /path

# Also move the date to just after the [Studio] tag
# ("[Studio] Title (26.10.31)" -> "[Studio] 26.10.31 Title")
./video-manager-ultimate.sh --date-format yy.mm.dd --date-first rename /path

# Tidy names after the studio tag: one spelling per studio (5kporn -> 5KPorn),
# dotted names to words, drop 1080p / x265 / XXX / rq / hash ids, stray dashes.
# Extra studio spellings go in ~/.config/vmgr/studios.conf as alias=Canonical lines
./video-manager-ultimate.sh --date-format yy.mm.dd --date-first --tidy rename /path

# List files that are the same scene once names are standardized (same studio,
# date and title, whatever the spelling or encoding tags); report only
./video-manager-ultimate.sh similar /path

# Report leftover files (.nfo, .url, Thumbs.db ...); --apply moves them to the trash
./video-manager-ultimate.sh junk /path
./video-manager-ultimate.sh junk /path --junk-ext nfo,url --junk-partial --apply

# Get front (folder.jpg) and back (2.jpg) covers from ThePornDB; preview first.
# Needs an API token in ~/.config/vmgr/tpdb_token; folder names are sent as searches.
./video-manager-ultimate.sh --dry-run covers /path --fetch-covers
./video-manager-ultimate.sh covers /path --fetch-covers
# Report folders missing a cover image (folder.jpg)
./video-manager-ultimate.sh covers /path
./video-manager-ultimate.sh covers /path --cover-name folder.jpg,cover.jpg --all-folders --cover-report missing.txt

# Create the missing covers: a frame from the first video, or folder.png converted (needs ffmpeg)
./video-manager-ultimate.sh --dry-run covers /path --make-covers
./video-manager-ultimate.sh covers /path --make-covers --cover-position 20 --cover-width 480

# Flatten directory structure
./video-manager-ultimate.sh flatten /path

# Find duplicates
./video-manager-ultimate.sh duplicates /path

# Batch processing
./video-manager-ultimate.sh batch
```

### Subtitle Operations
```console
# Basic subtitle generation
./video-manager-ultimate.sh subtitles /path

# Advanced options
./video-manager-ultimate.sh --model medium --format srt --language en subtitles /path

# GPU-accelerated with parallel processing
./video-manager-ultimate.sh --gpu --parallel 4 subtitles /path

# Pick the model by video length (short videos get a bigger model)
./video-manager-ultimate.sh --model auto subtitles /path

# Names and jargon hint, language-tagged files (movie.en.srt), faster decoding
./video-manager-ultimate.sh --prompt "Grafana, Kubernetes" --language en --lang-tag --batched subtitles /path

# Translate speech to English subtitles
./video-manager-ultimate.sh --translate subtitles /path

# Speaker labels (needs faster-whisper, pyannote.audio and HF_TOKEN; not tested here)
HF_TOKEN=hf_xxx ./video-manager-ultimate.sh --speaker-diarization subtitles /path
```

Subtitles use `whisper-ctranslate2` (faster-whisper) when installed, which is several times
faster than `whisper` on CPU: `pip install whisper-ctranslate2`. `--backend whisper` forces the
old CLI. Audio is extracted with ffmpeg first, a VAD filter and confidence thresholds cut
hallucinated text over silence, and lines wrap at 42 characters (2 per cue). Other switches:
`--sensitive` (quiet videos: finds soft speech, adds some wrong lines in noisy scenes),
`--no-vad`, `--no-split-lines`, `--no-extract-audio`, `--no-tidy` (keep Whisper's exact timing and repeats),
`--punctuation`. `large` means `large-v3` on the faster-whisper backend.

### Organization Operations
```console
# Organize files by subfolder names
./video-manager-ultimate.sh --organize-target /folders --organize-search /search --organize

# Undo last operation
./video-manager-ultimate.sh --undo-organize

# List undo operations
./video-manager-ultimate.sh --list-undo
```

### Music and Offline Plans

```bash
vmgr catalog /mnt/nas/Music              # while the drive is connected: records tags
vmgr catalog-search "nina simone"        # artist/album/title, works with the drive offline
vmgr music ~/Music                       # report where each file would go (artist/album/track)
vmgr music ~/Music --apply               # move them (Undo restores)

# a drive that keeps dropping: plan from the catalog, apply when it is back
vmgr music-plan /mnt/nas/Music --plan-file music.plan
vmgr rename-plan /mnt/nas/Videos         # same for video rename / flatten-plan
vmgr plan-apply music.plan               # run again after a drop to resume

# or all of it, unattended (cron-friendly; exit 2 = drive offline / work pending)
vmgr auto /mnt/nas/Music --tasks music,rename --wait 600
```

Options: `--music-pattern '{artist}/{year} - {album}/{track} - {title}'`, `--music-dest <dir>`, `--plan-file <file>`.

### Multi-Drive Catalog
```console
# Scan a drive or folder into the catalog (incremental: unchanged files are not re-hashed)
./video-manager-ultimate.sh catalog /mnt/d

# Drives with online/offline status and totals
./video-manager-ultimate.sh catalog-list

# Search by name, hash prefix, resolution or camera; drives that are unplugged are included
./video-manager-ultimate.sh catalog-search "season 2" video
./video-manager-ultimate.sh catalog-search --min-size 1G --older 1y   # filters work without a term

# Duplicates across every cataloged drive, and a text report
./video-manager-ultimate.sh catalog-duplicates [--all]
./video-manager-ultimate.sh catalog-report
./video-manager-ultimate.sh catalog-export [file] [csv|json]
```

### Reddit
```console
# Download images and videos from a subreddit
./video-manager-ultimate.sh reddit EarthPorn ~/Pictures/earthporn 100

# Guided API setup: unlocks galleries and full-speed downloads (checks the login before saving)
./video-manager-ultimate.sh reddit-setup
```

### Workflows
```console
# New collection setup (flatten + rename + detect duplicates)
./video-manager-ultimate.sh workflow-new /path

# Deep clean (dash removal + spacing + bracket notation)
./video-manager-ultimate.sh workflow-clean /path
```

## Configuration

Access settings through the interactive menu: Main Menu → Settings → Organize Settings

Or use command-line flags:
```console
--organize-target <path>    # Set default target folder
--organize-search <path>    # Set default search path
--dry-run                   # Preview without changes
--verbose / --quiet         # Output verbosity
```
