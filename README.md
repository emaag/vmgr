# vmgr

A Bash video library manager for Linux, macOS, WSL and Git Bash. Rename, organize, find duplicates and generate subtitles, with a preview before anything changes and undo afterwards.

```console
$ vmgr --dry-run rename Videos
  ○ Acme - beach day.mp4
    → [Acme] beach day.mp4
  ○ Acme - mountain hike.mp4
    → [Acme] mountain hike.mp4
```

## Install

```console
git clone https://github.com/emaag/vmgr.git
cd vmgr
./install.sh
```

Or run it in place with `./video-manager-ultimate.sh`, which opens the interactive menu.

## What it does

| Task | Details |
|------|---------|
| Rename | Bracket, title case, snake case or junk-stripping patterns, with date handling |
| Organize and flatten | Sort files into folders by name, or pull them up to one level |
| Duplicates | Hash-based detection, on one drive or across many |
| Catalog | Search your drives even when they are unplugged (needs `jq`) |
| Music | Organize audio by tags, plan while a drive is offline, run unattended (needs ffprobe) |
| Subtitles | Whisper-based, with GPU and parallel jobs |
| Cleanup | Find junk files and missing cover art |

## Requirements

### Core
| Requirement | Notes |
|--------------|-------|
| Bash | 4.0+ |
| SHA-256 utility | `sha256sum` or `shasum` |
| Standard Unix utilities | `find`, `sed`, `awk`, `grep` |

### Optional
| Component | Purpose |
|-----------|---------|
| Whisper (`pip install -U openai-whisper` or whisper.cpp) | Subtitle generation |
| ffprobe | Video metadata |
| whisper-ctranslate2 (`pip install whisper-ctranslate2`) | Faster subtitle generation (recommended) |
| ffmpeg | Audio extraction for subtitles |
| pyannote.audio | Speaker labels (optional) |

### Platform Support

| Platform | Notes |
|----------|-------|
| Linux | Native support |
| macOS | Requires Bash 4.0+ |
| WSL | Windows Subsystem for Linux |
| Git Bash | Windows |

**Supported path formats:** Unix (`/home/user/Videos`), WSL (`/mnt/c/Users/user/Videos`), Windows (`C:\Users\user\Videos`, auto-converted).

**Supported video formats:** mp4, mkv, avi, mov, wmv, flv, webm, m4v, mpg, mpeg, 3gp.

## Logs and undo

**Logs**
- Location: `~/.video-manager-logs/`
- Format: timestamped with operation details
- Access: via menu (Utilities → View Logs) or direct file access

**Undo operations**
- Renames, flattens and organize runs are logged automatically (one undo log per operation; a batch is one operation)
- Undo log location: `~/.video-manager-logs/undo-history/`
- Undo from the menu (Utilities → Undo Last Operation) or CLI: `--undo-organize [ID]`, `--list-undo`
- Deleting duplicates moves them to a hidden `.vmgr-trash` folder (undoable; Utilities → Empty Trash deletes them for good). Turn the log off with Settings → Granular Controls → Undo System; duplicates are then deleted permanently

## Documentation

| Guide | Covers |
|-------|--------|
| [Commands](docs/COMMANDS.md) | Every command and setting |
| [User guide](docs/USER-GUIDE.md) | All features in detail |
| [Installation](docs/INSTALLATION-GUIDE.md) | Setup and troubleshooting |
| [Quick reference](docs/QUICK-REFERENCE.md) | Cheat sheet |
| [Subtitles](docs/SUBTITLE-FEATURE-GUIDE.md) | Subtitle generation |
| [Cross-platform](docs/CROSS-PLATFORM.md) | Platform notes |
| [Tab completion](docs/TAB-COMPLETION.md) | Shell completion |
| [Changelog](CHANGELOG.md) | Version history |

## License

[MIT](LICENSE)
