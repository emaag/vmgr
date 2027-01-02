# Changelog

All notable changes to Video Manager Ultimate will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased]

### Changed
- Menus use up to 96 columns, so descriptions fit on one line. Finish screens show a bar for covers and offer the next step on one key.
- Arrow keys in the menus: Up and Down move a highlight, Enter or Right opens the item, Left or Esc goes back. Each menu keeps its place, and one taller than the window scrolls. Number and letter keys work as before. They also work in yes/no questions, the folder prompt, the next steps after an operation, batch folders, recent folders, and the advanced subtitle and catalog settings, which no longer need a typed number.
- Smoother navigation: menus repaint in one step instead of blanking the screen, the folder browser moves the highlight at once and reads the preview when the keys pause, and an "Invalid option" message no longer holds up the next key.
- Easier to use: `?` explains the menu you are in, and the main menu has `F` (choose the folder), `D` (dry run) and `U` (undo the last change). A folder you have chosen is offered again with Enter instead of the folder browser, and renames show the new names before asking.
- `vmgr help` lists the usual commands and `vmgr help rename` explains one. A mistyped command gets a suggestion instead of the whole manual, and `vmgr <folder>` opens the menu with that folder chosen.
- "Which movie is this?" starts on the movie with the same number in its title (part 16, not part 9), or on "None of these" when there is none.
- The movie picker shows real cover pictures in terminals that support sixel (such as Windows Terminal 1.22 and later) when `img2sixel` is installed; `V` shows them larger. Elsewhere covers are still drawn with characters, now in full color in Windows Terminal.

### Fixed
- The poster wall is saved in the library folder (`L:\Films\Poster wall.html`) instead of inside WSL, and its Play and Open folder links work for libraries on a mapped network drive. It links to the covers instead of holding copies, so a large library no longer makes a page of 100 MB. **Copy path** copies a movie's folder, to paste in File Explorer.
- The folder browser keeps responding on slow network drives: previews are read in the background, and each folder is read once instead of twice.
- Renaming names written with underscores: `studio_some_long_title.mp4` became `[Studio_some_long_title].mp4`, with the whole name as the studio. Only the first word is the tag now, and renaming again repairs names made that way. `--tidy` also drops a leading video site.
- Renaming a video renames its subtitles too (`name.srt`, `name.en.srt`, `name_EN.vtt`), so players still find them. Undo puts both back. Flattening a folder moves them up with the video.
- `--tidy` drops what releases add at the end of a name: `SD MP4 GROUP`, `720p-Group`, `[Group]`. Years, part numbers and tags such as `[BTS]` stay.
- Quiet videos: `--sensitive` also listens for soft speech. The finish screen says "No talking found" for a long stretch without any, and what to try.
- `--prompt` works through the whole video with faster-whisper; it only reached the first half minute. Plain words with commas between them are enough.
- Subtitles start when the line is spoken. Whisper often timed the first word of a line many seconds early, so the line was gone before it was heard. Lines that repeat in flashes are merged.
- Windows paths such as `C:\Users\me\Videos` work again, with or without quotes. A Windows drive that WSL has not mounted is named, with the command to mount it, instead of looking like an empty folder.
- A cover made for a folder with `%` in its name was written to the wrong place.
- Titles with a leading zero ("Movie 06") match on Windows too.
- `auto --dry-run` no longer files a waiting plan as done. A plan whose moves are impossible (name taken, file gone) goes to `plans/blocked` and `auto` exits 1, instead of being called complete.
- `--music-dest` redirects only music plans; a rename or flatten plan used to end up in the music folder.
- `plan-apply` exits 0 when everything is done, 1 when a move failed, 2 when the drive is offline and 3 when a move is impossible.
- Undo keeps its record when some files could not be restored, so it can be run again, and handles names containing `|`. A dry-run undo creates no folders.
- The saved default profile now applies to commands too, and flags such as `--dry-run` win over it. Quotes in saved settings are kept; a damaged profile is refused.
- Typing a path in the folder browser (`T`) shows the text as you type, and a whole path can be pasted after the folder that is filled in.
- Reddit downloader: RedGifs and similar links are downloaded from Reddit's own copy (silent, up to a minute; needs the API login) instead of being skipped, as are crossposted videos and image links with a query string. GIFs come from the original, else from Reddit's saved GIF or MP4, and dead pictures from Reddit's saved picture; Giphy and single-image Imgur pages work too. If the API refuses, the public feed is tried. Posts linking to other sites are counted by site. A stalled download gives up, a stopped one leaves no broken file, and `~` works in the output folder.
- Check Cover Art offers to create the covers it finds missing, and its summary shows how many were checked, missing and created instead of "Nothing to report".
- Junk cleanup leaves `movie.nfo` and other Jellyfin or Kodi details alone.
- Names with accents are no longer cut in the middle of a letter when there is no UTF-8 locale (cron, Git Bash), and Git Bash no longer hashes every file twice.
- Cover fetching stops completely when ThePornDB refuses or limits requests.

### Added
- The poster wall works for any folder with videos: loose ones get a card each, with the picture of the same name or a still from the video, and the studio, date and title from the name.
- **Sort New Videos** (File Operations, 9; or `vmgr sort <folder>`): moves new videos into the folders you have, by star first and then by studio. It lists them and asks first, matches whole names only, never overwrites, and Undo puts everything back. More than 5 videos of one star or studio without a folder get one among the new videos, and a video that is there already goes to `dupes`.
- **Rounded corners** (Settings, Colour theme, R): highlights and keys get round ends. Off by default, because the font needs the shapes; Nerd Fonts and Windows Terminal have them.
- **Fix Sideways Photos** (File Operations, Image Operations, 6; or `vmgr photos <folder>`): finds JPG photos whose camera note says they are sideways and turns the picture itself, without loss of quality when `jpegtran` is installed. Undo puts the originals back.
- Fix Sideways Photos can also look at the pictures themselves (`vmgr photos <folder> --look`), for photos whose note is missing or wrong. A model that runs on your own computer (downloaded once, 77 MB) says which way is up. A page shows the photos as they would look, you can leave some out, and doubtful ones are left alone. Needs `python3` with `onnxruntime`. Checking the notes is much faster on network drives.
- Files that Dropbox or OneDrive keeps online only are no longer read, because that downloads them (WSL). Library health, duplicates, subtitles, covers, music and image conversion leave them out and say how many; the catalog lists them by name and size. `--include-online`, or `O` in Settings, reads them too.
- **Poster wall** (`gallery <dir>`, or `W` in the Movie Library): one web page with every cover, details, search, filters and a play link. It works offline and stays on your computer.
- **Colour themes**: ocean, neon, cherry, midnight, gold and plain, in Settings (`T`). Your choice is remembered.
- **Covers in the terminal**, in the folder browser and in "Which movie is this?" (needs `chafa`; Settings `C` turns them off).
- The main menu shows your library at a glance once you choose its folder (`M` in the Movie Library): movies, size, covers, details and Reddit favourites.
- **Movie Library** (`L` on the main menu), using the ThePornDB match that finds covers:
  - `movie-info <dir>` saves title, year, studio, cast and more as `movie.nfo`, which Jellyfin and Kodi read.
  - `movie-rename <dir>` renames movie folders, and the files named after them, to `Title (Year)`. It previews unless `--apply` is given, and Undo restores the names.
  - `new-movie <video or folder>` does it all for a download: its own folder, the name, details and covers, plus subtitles with `--subtitles`.
  - `health <dir>` reports videos that cannot be read or are cut short, low resolution, likely duplicates, and missing covers, details and subtitles.
- `--choose` (and a question in the menus) shows the possible movies when a match is unclear, instead of skipping the folder.
- Reddit: favourites (`reddit-favorites`, `reddit-update`), sort order and period in the menu, and three downloads at a time (`REDDIT_PARALLEL`). Files downloaded before and since deleted are not fetched again (`--again` does).
- **`--fetch-covers`** (covers): looks each folder name up on ThePornDB and saves the front cover as `folder.jpg` and the back as `2.jpg`, including a missing back beside an existing front. Needs your own API token in `~/.config/vmgr/tpdb_token`; folder names are sent to ThePornDB as search terms. Only an exact title match is used; several matches are skipped (a year in the folder name narrows them), no match falls back to a video frame, and existing files are never overwritten. In the Cover Art menu `F` turns it on or off (on by default once a token is saved).
- **`vmgr auto <dir>`**: the whole offline pipeline unattended, for cron or a timer. It finishes any plan an earlier run left pending, waits for the drive (`--wait`), catalogs, plans and applies each task in `--tasks` (`music`, `rename`, `flatten`), resumes after a drop (`--attempts`) and catalogs again. Exit 0 = done, 2 = drive offline or work pending. A lock keeps runs from overlapping; plans move from `plans/pending` to `plans/done` when they finish; `--dry-run` writes the plans and applies nothing.
- **Music & Offline Plans** entry on the main menu (`M`): report and organize music, plan music/rename/flatten from the catalog, apply a plan, run auto, and set the music layout and destination.
- **Accent-insensitive catalog search**: `bjork` finds Björk, `motley crue` finds Mötley Crüe, in names, folders and tags.
- **Audio tags in the catalog**: `catalog` now records artist, album artist, album, title, track, disc, year, genre and bit rate for every audio file (mp3, flac, m4a, ogg, opus ... all read through ffprobe), and `catalog-search` matches artist, album and title and shows them with each result, offline drives included. Audio records cataloged before this are probed again on the next scan (when metadata is on); everything else stays incremental.
- **`vmgr music <dir>`**: organizes audio into `<albumartist>/<album>/<track> - <title>.<ext>` from the tags. Report only until `--apply`; honors `--dry-run`; moves are undoable. `--music-pattern` changes the layout (`{albumartist} {artist} {album} {title} {track} {disc} {year} {genre}`), `--music-dest <dir>` builds the library elsewhere. An album folder with several track artists and no album artist becomes "Various Artists"; multi-disc albums get `D-NN` track numbers; files with no tags are left alone; a name that is already taken is reported, never overwritten; `folder.jpg`/`cover.jpg` travel with their album and emptied folders are removed. Undo now also removes folders it emptied.
- **Offline plans for a drive that drops** (a NAS): `music-plan`, `rename-plan` and `flatten-plan` work out the change from the catalog alone, with the drive disconnected, and write a plan file (`--plan-file`, default `~/.video-manager-logs/plans/`). `plan-apply <plan>` carries it out when the drive is back: moves already done are skipped, a drive that vanishes mid-run stops it cleanly with the number left, and running it again resumes. `--dry-run` previews; moves are recorded for undo.

## [1.12.0] - 2026-11-21

### Added
- **`vmgr covers <dir>`**: reports the folders that have no `folder.jpg`, with a summary of how many do and don't. By default it checks only folders without subfolders (`--all-folders` checks every folder), matches names case-insensitively, and can look for several names (`--cover-name folder.jpg,cover.jpg`), restrict itself to folders that hold videos (`--with-videos-only`), list the folders that already have a cover (`--show-present`) and write the missing ones to a file (`--cover-report <file>`). With no directory it uses the current folder. There is a Cover Art Check entry on the main menu, and every setting is saved with configuration profiles.
- **`--make-covers`** (covers): creates the missing covers. A folder with a `folder.png` (or `.jpeg`/`.webp`/`.bmp`) gets it converted; otherwise a frame from the folder's first video is used (`--cover-position <pct>`, default 10; `--cover-width <px>`, default 640, never enlarges; needs ffmpeg). It never overwrites a cover, skips folders with nothing to make one from and says so, and `--dry-run` lists what it would create. A video ffmpeg cannot read falls back to the thumbnail saved next to it (`video.mp4.jpg`), and a failure shows ffmpeg's error.
- **`vmgr junk <dir>`**: finds leftover files beside the videos (`.nfo`, `.parts`, `.url`, `.lnk`, `Thumbs.db`, `.DS_Store`, `desktop.ini` by default; `--junk-ext` changes the list). It only reports; `--apply` moves them to the `.vmgr-trash` folder so Undo can restore them, and honors `--dry-run`. Unfinished downloads (`.!qB`, `.part`, `.crdownload`, ...) are only included with `--junk-partial`. With no directory it uses the current folder; `--apply` always needs one. A Junk Cleanup entry is on the main menu, and the settings are saved with configuration profiles.
- A missing directory now prints a one-line usage hint instead of the whole help text.
- **Rename Options menu** (File Operations > `R`): pick the naming pattern, date format (off, yy.mm.dd, yyyy-mm-dd, dd.mm.yyyy), date placement, tidy and the studio spellings file without CLI flags, with a live before/after example. The File Operations menu shows the current choice next to Rename Files, and the settings are saved with configuration profiles.
- **`vmgr similar <dir>`**: lists files that look like the same scene after standardizing names (same studio, date and title, ignoring spelling, `(21.01.2026)` versus `26.01.21`, and tags like `1080p` or `rq`), largest first, plus files that share a studio and date with different titles. Report only; `vmgr duplicates` still compares contents.
- **`--tidy`** (rename): one spelling per studio from a built-in table plus `~/.config/vmgr/studios.conf` (or `--studios <file>`, lines of `alias=Canonical`); dotted and dashed names become title-cased words (`26.11.04.nellie.pull.my.hair.480p` -> `26.11.04 Nellie Pull My Hair`); encoding tags, `XXX`, `PRT`, `rq` and trailing hash ids are dropped; en/em dashes and a leading dash are removed; `Name 4023 Name, 18` collapses to `Name, 18`. Runs after `--dates`/`--date-first`.
- **`--date-first`**: moves the date to just after a leading `[Studio]` tag (`[Studio] Title (26.10.31)` -> `[Studio] 26.10.31 Title`), dropping its parentheses. Names with no tag or no date are left alone. Implies `--dates`.
- **`--date-format <fmt>`**: like `--dates` but writes `yy.mm.dd`, `yyyy-mm-dd` or `dd.mm.yyyy`. Dates now also match two-digit years read year first (`26 11 03`, `26.11.03`, years 00-39), space as a separator, and `mm.dd.yyyy` when the month would be over 12 (`08.26.2015`).
- **Faster subtitles**: `vmgr subtitles` now prefers `whisper-ctranslate2` (faster-whisper, int8 on CPU) when installed, and falls back to `whisper`. `--backend auto|faster|whisper` overrides it. Audio is decoded once to 16 kHz mono WAV with ffmpeg first (`--no-extract-audio` to skip).
- **Fewer hallucinated cues**: Whisper now runs with `condition_on_previous_text False` and no-speech, logprob and compression thresholds, plus a VAD filter on faster-whisper (`--no-vad` to turn off). A video whose output has no cues counts as "no speech".
- **More subtitle options**: `--model auto` (medium up to 10 min, small up to 45 min, base beyond), `--batched`, `--translate`, `--lang-tag` (`movie.en.srt`; skip-existing recognises both names), `--no-tidy`, and `--speaker-diarization` (needs pyannote.audio and a Hugging Face token; untested). SRT cues shorter than 1 s are stretched where there is room and overlaps are trimmed.
- **Live progress per file**: while a video is transcribed, one line shows a bar, percent, elapsed time and ETA, read from Whisper's own progress output. It replaces Whisper's raw progress dump and the harmless GPU-probe warning, and appears only when one file runs at a time on a terminal (`SUBTITLE_LIVE_PROGRESS=false` restores the old output). Whisper's errors are still shown when a file fails.
- **Safer auto language**: `--language auto` no longer trusts Whisper's guess from the first 30 seconds, which is often music and made it pick a wrong language and invent text. vmgr now samples three points with the tiny model and votes, and falls back to English (`SUBTITLE_FALLBACK_LANGUAGE`) when confidence is low (faster-whisper only; adds about 35 s per file; `SUBTITLE_DETECT_LANGUAGE=false` turns it off).
- **Runaway cues**: SRT cues longer than 10 s (`SUBTITLE_MAX_CUE_SEC`) are cut to 10 s. Whisper sometimes stretches one hallucinated line over minutes of music or silence.
- **Hallucinated cues dropped**: a cue that outlasts the 10 s cap and holds 3 words or fewer (or one repeated word) is removed instead of being cut to 10 s. `SUBTITLE_DROP_RUNAWAY=false` keeps and cuts it instead.
- **Faster language detection**: the tiny model loads once for all three samples (about 30 s per file, against several minutes with three separate runs on a slow file). Falls back to the old method when `faster_whisper` can't be imported.
- **Readable cues**: lines wrap at 42 characters, 2 per cue, using word timestamps (`--no-split-lines` to turn off). `--prompt <text>` passes names and jargon to Whisper. `--punctuation` enables the capitalization fix.

### Changed
- **`vmgr duplicates` is much faster on large collections**: a file is only hashed in full when another video has the same size and the same first and last megabyte; files with a unique size are never read. Results are unchanged.
- **`organize` scans once**: it reads the search path a single time and matches subfolder names against that list (one `awk` pass) instead of running a `find` per subfolder. A real run of 3,000 files and 100 subfolders went from 329 s to 22 s.
- **No process per log line or per file**: `log_message` formats its timestamp with the `printf` builtin instead of forking `date` (every command logs, and forks are slow on WSL); the `basename`, `dirname`, `tr` and `type -t` calls in the rename, organize and progress loops use parameter expansion; `is_video_file` and `is_image_file` no longer loop over the extension list.
- Folder names in `organize` match file names literally. Before, `[2006] Show` was used as a `find` pattern, so the brackets acted as a character class.

### Fixed
- Pressing Ctrl-C (or sending SIGTERM) while `vmgr subtitles` was still preparing a file, before whisper started, did not stop the run: the signal was held until the preparation finished, the handler found no whisper process to kill, and whisper then ran to the end of the file before the command returned. The interrupt flag is now checked before whisper starts and again right after it launches.
- `organize` no longer retries files it already moved for an earlier subfolder (each subfolder's matches piled up in one list, which produced "Failed to move" errors).
- The pseudo-terminal tests for the browser and the menus no longer fail under load: the drivers wait for the first screen and for the exit marker instead of reading fixed one-second windows.
- Existing `.vtt` subtitles are no longer judged incomplete, deleted and regenerated on each run.
- `fix_punctuation` now edits only cue text, not cue numbers, timestamps or the WEBVTT header.
- The directory browser no longer freezes for tens of seconds on network folders (WSL 9p/NAS mounts): it lists with one `find` call instead of a stat per entry.
- `--model large` works with `whisper-ctranslate2` (it is passed as `large-v3`).
- The subtitle tests ran the real `whisper-ctranslate2`; they now drive a mock, and cover the new options.
- `--edit` now opens each new subtitle in `$EDITOR`. The speaker-diarization option was never implemented and has been removed.

- **Naming patterns for rename**: `vmgr --pattern <name> rename <dir>` chooses `bracket` (the default and previous behavior), `title-case`, `snake_case` or `strip-junk` (removes encoding tags such as `1080p`, `x264` and `WEB-DL`). Applies to `--dry-run`, undo and the `workflow` commands too.

- **Dates as dd.mm.yyyy**: `vmgr --dates rename <dir>` rewrites dates in names (`2024-03-05`, `2024.03.05`, `20240305`, `05-03-2024`) as `05.03.2024`, after whichever naming pattern is in use. A date with the day first is read day first, and impossible dates are left alone.

### Fixed
- A space before the extension (`foo bar .mkv`) is removed by bracket notation.
- Bracket notation no longer splits names that start with an accented or non-Latin letter (`Café - Title.mp4` was renamed `[Caf] é Title.mp4`); it now gives `[Café] Title.mp4`.
- A name that is already just `[Studio].mp4` no longer gets a space inserted before the extension, and leading whitespace in a name is trimmed.

### Changed
- CI now also runs the tests under Windows Git Bash (best effort, never blocks a merge). Tests no longer depend on GNU-only `touch -d`, so the suite passes on macOS again. Known Git Bash gaps are listed in `docs/CROSS-PLATFORM.md`.

---

## [1.11.0] - 2026-10-22

The catalog can be exported, searched by size, age and length, and shows every duplicate group on request.

### Added
- **Catalog search by size, age and length**: `catalog-search --min-size 1G --older 1y` (also `--max-size`, `--newer`, `--min-duration`, `--max-duration`) narrows by file size, modification time and duration. A filter can stand in for the search term; results show the duration.
- **See every duplicate group**: `catalog-duplicates --all` lists all groups instead of the first 200, and the menu offers to show them all when the list is cut short.
- **Catalog export to CSV or JSON**: `vmgr catalog-export [file] [csv|json]` (and Export Catalog in the menu) writes every record, with its drive label, for spreadsheets and scripts. The format follows the file extension, defaulting to CSV.

---

## [1.10.0] - 2026-10-22

The trash can be emptied by age, undo restores catalog records, and config, the command line and the installer now have tests.

### Added
- **Undo restores catalog records**: undoing "duplicates to trash" from the catalog puts the removed records (and the drive's file count and size) back, so the duplicate shows up again without a rescan.
- **Empty Trash by age**: `--empty-trash 30` (or the prompt in Utilities > Empty Trash) deletes only trashed batches at least that many days old. Newer batches stay in the trash and remain undoable; only the undo logs of deleted batches are retired.

---

## [1.9.1] - 2026-10-18

Subtitle generation can be cancelled safely and reports what failed.

### Added
- **Safe cancel while generating subtitles**: Ctrl-C now stops Whisper at once, removes the half-written subtitle and ends the run (a batch stops too). Re-running continues where it left off, since finished videos are skipped.
- **Failure report**: videos that failed or timed out are listed by name when subtitle generation finishes, including parallel runs.

---

## [1.9.0] - 2026-10-18

Image conversions can be undone, cataloging shows live progress, and the duplicate tools stay quick on very large catalogs.

### Added
- **Image conversion can be undone**: JPEG to JPG renames are recorded, and PNG, WebP and HEIC conversions now move the original to the folder's `.vmgr-trash` instead of deleting it. Utilities > Undo Last Operation puts the originals back and moves the converted .jpg files out of the way. Empty Trash deletes the originals for good.
- **Live progress while cataloging**: a count of media files found while a drive is listed, hashing and record preparation with a time-left estimate (updated every second, also for very large files), and an "Updating the catalog" step. Hashing now works in batches of 32 files so the bar keeps moving on big videos.
- **Tab completion for Reddit**: `--sort` and `--time` values are completed, and the subreddit position (including `a,b,c` lists) no longer offers folder names.

### Changed
- **Cross-drive cleanup candidates and the duplicate plan are much faster on big catalogs**: they now read the catalog text directly instead of loading it into jq. With 200,000 records the check takes about 6 s instead of 33 s and uses 13 MB instead of 368 MB, with identical results.
- **The cross-drive duplicate report no longer loads the whole catalog**: it is built from the catalog text, so with 200,000 records it uses 13 MB instead of about 565 MB and the filtered report takes 13 s instead of 58 s. It prints the first 200 groups (`DUPLICATE_REPORT_GROUPS`) and says how many more there are; the totals always count every group.

---

## [1.8.0] - 2026-10-18

Download several subreddits at once, and the catalog tells you when a drive's index is getting old.

### Added
- **Download several subreddits in one run**: Reddit menu > Download Several Subreddits (or `vmgr reddit a,b,c <dir>`). Each subreddit goes into its own folder, one failing subreddit doesn't stop the others, and a results list at the end shows what each one downloaded.
- **Catalog freshness warnings**: the catalog menu and Cataloged Drives list flag any drive that hasn't been scanned for 30 days (or ever), with how long ago it was last scanned. The limit is `CATALOG_STALE_DAYS` in the config.

---

## [1.7.0] - 2026-10-18

The multi-drive catalog now handles large libraries, and duplicate copies can be cleaned up across drives.

### Added
- **Clean up duplicates across drives**: after the cross-drive duplicate report, pick a drive and its extra copies are moved to that
  drive's own `.vmgr-trash` (undoable, and the catalog is updated at once). A copy is moved only when an identical copy exists on
  **another drive that is online right now**, and only if both files still match the size and modification time the catalog recorded;
  anything that changed since the scan, or whose other copy is gone, is left alone with a note to rescan. Copies that exist only on
  one drive, or only on an offline drive, are never offered. Dry run previews it.

### Changed
- **Catalog scales to large libraries**: scanning, searching and merging were reworked after a stress test with 20,000 real files and a 200,000-record catalog. First scan of 20,000 files dropped from about 320 s to about 20 s; an unchanged rescan takes about 2 s and leaves the catalog file untouched. Hashing is batched, files are classified in a single awk pass, and the catalog is stored one record per line (still valid JSON; older catalogs are converted automatically). Searching is about 10x faster and merging a small scan into 200,000 records uses about 5 MB instead of about 394 MB.

### Documentation
- The user guide, installation guide and quick reference were brought in line with 1.6.0: new overview and feature list, a quick
  start and first-run walkthrough for the current interface (single-key menus, directory browser, dry-run then apply, undo), a File
  Operations menu section that matches the real screens, the Subtitle Generation and catalog menus, an *Undo and Trash* section,
  rewritten Utilities and Settings sections, the full command table (catalog, Reddit, trash, undo), the FAQ, the version history, and
  the example output (generated by the real program). Tab completion now knows the catalog, Reddit and trash commands.

---

## [1.6.0] - 2026-10-18

The multi-drive catalog is real (it was a stub), the Reddit downloader no longer leaves empty folders and has a guided API setup,
and log messages stop mangling Windows paths.

### Highlights
- **Multi-Drive Catalog**: scan drives into a searchable, incremental catalog that keeps working when a drive is unplugged, with
  duplicates across drives.
- **Reddit API Setup**: a guided screen that checks your login with Reddit before saving it, to unlock galleries and full speed.
- **Reddit downloader fixes**: no more empty folders, clear reasons when nothing downloads, names validated up front.

### Added
- **Multi-Drive Catalog** (previously a stub): scan a drive or folder into a catalog of every media file with its size, modification
  time, SHA-256 hash and metadata (video/audio resolution, codec and duration via `ffprobe`; image dimensions and camera via
  `exiftool` or ImageMagick). Scans are **incremental**: files whose size and modification time are unchanged are not hashed or
  probed again, and the run reports `new / updated / removed / unchanged`. A scan only changes records under the folder scanned.
  Drives are identified once per mount point (UUID, Windows volume ID, or a hash of the mount point) and paths are stored relative
  to it.
- **Cataloged Drives** lists each drive as online or offline with type, totals, a per-media-type breakdown and last scan.
  **Search** matches names and folders, a hash prefix, an exact resolution or a camera, and includes drives that are offline (marked
  with a hollow dot). **Duplicates** are found across every drive and name the drive each copy is on. **Export** writes a text
  report. Offline drives are forgotten after `CATALOG_OFFLINE_RETENTION` days (0 keeps them).
- **Catalog Several Drives** uses the Batch Processing queue screen and per-drive results list; the scan screen lists detected
  drives (`/mnt/*`, `/media`, `/Volumes`) with free space.
- Catalog command line: `catalog <dir>`, `catalog-list`, `catalog-search <term> [video|image|audio]`, `catalog-duplicates`,
  `catalog-report [file]` (with tab completion). `--dry-run catalog` previews the counts without writing.
- **Reddit API Setup** (Reddit menu > 2, or `vmgr reddit-setup`): a guided screen for the credentials that unlock galleries and
  full-speed downloads. It shows the steps for creating a "script" app (and can open the page), takes the client ID and the secret
  (typed hidden, never echoed or logged), **checks the login with a real token request before saving**, explains a rejection and
  lets you retry, and writes `~/.vmgr-reddit.conf` readable only by you, keeping any other settings in it. With a login already
  saved it can test, replace or delete it. The Reddit menu shows whether a login is saved, and the download screen and the
  "galleries skipped" message point to the setup.

### Changed
- The Reddit token request passes the credentials to `curl` on stdin instead of `-u`, so they no longer appear in the process list.

### Fixed
- **Reddit downloader left empty folders and unclear failures.** The output folder is now created when the first file is about to be
  saved, so a failed request (HTTP 404 for a missing, banned, private or quarantined subreddit; Reddit's 302 redirect for one that
  does not exist) no longer leaves an empty folder behind. A run that saves nothing (a subreddit of galleries, which need API
  credentials, of text posts, or only failures) now says "Nothing was downloaded", explains why, returns a failure instead of
  "Downloaded 0 items", and removes a folder it created. Subreddit names are validated up front (letters, numbers and underscores,
  2-21 characters), so a file path pasted by mistake is refused before any folder is named after it. A 404 now explains that Reddit
  also answers 404 for banned, private and quarantined subreddits; the summary card says "Downloaded N" instead of "Files moved".
- Log messages are printed literally: a backslash in a message (a Windows path such as `C:\Users\emaag`) was treated as an escape and
  mangled by `echo -e`.
- Drive detection: a mount point of `/` was typed "Network" (the check grepped `mount` for `/`, which matches every line) and
  labelled `/`; it is now matched exactly and called "System drive". The drive-id fallback no longer needs `md5sum` (absent on macOS).

---

## [1.5.0] - 2026-10-18

Duplicate deletion is now undoable, and subtitle generation copes with silence and runs in batches like everything else.

### Highlights
- **Deleted duplicates go to an undoable trash** (`.vmgr-trash`), with **Empty Trash** to delete them for good.
- **Whisper filler is cleaned up**: silent or music-only videos no longer get a subtitle full of `.` cues.
- **Batch Subtitle Generation** uses the same folder queue and per-folder results as Batch Processing.

### Added
- **Trash for duplicates**: "Find and Delete Duplicates" moves the extra copies to a hidden `.vmgr-trash/<timestamp>/` folder
  inside the scanned folder (same drive, so the move is instant, with each file's relative path kept) and records them in the undo
  log, so **Utilities > Undo Last Operation** puts them back. The confirmation is a single-key yes/no; with the Undo System switched
  off it stays a typed `yes` and deletes permanently, as before.
- **Empty Trash** (Utilities > 8, or `--empty-trash`) lists every trash folder the undo logs know about with its file count and size,
  asks before deleting for good, and retires the undo logs that pointed into it (kept as `.log.expired`).
- The summary card reports "Moved to trash" and "To reclaim (empty trash)" for these runs.
- Every recursive scan (duplicates, flatten, image conversion, subtitles, organize) skips `.vmgr-trash`, so trashed files are never
  rediscovered, flattened back out, or transcribed.
- Subtitle generation removes filler cues (`.`, `...`, punctuation only) that Whisper writes over silence and music. When nothing
  but filler is left, no subtitle file is written, the video is counted under "No speech found" on the summary card, and a
  hidden `.<name>.nospeech` marker makes the next run skip it instead of transcribing it again (delete the marker to retry).

### Changed
- **Batch Subtitle Generation** uses the folder-queue screen and per-folder results list of Batch Processing (browse, add every
  subfolder with videos, or type a path) instead of the old `[B] Browse [T] Type` prompt. Whisper is checked once up front, and
  each folder's summary line counts only that folder (it used to repeat the running total). A dry run previews and then offers to
  generate.

### Fixed
- The test suite no longer writes to the real home directory: `core.sh` overwrote the log and undo paths the tests set, so
  tests that rename or flatten files created undo records in `~/.video-manager-logs/undo-history`, where they could shadow a
  real operation for Undo Last Operation. Tests now re-apply their paths after loading `core.sh` and run under a throwaway `HOME`.

---

## [1.4.0] - 2026-10-18

A redesigned, faster interface plus a safety net: renames and flattens can now be undone, batch processing is
reachable and asks before it changes anything, and the output is quiet by default.

### Highlights
- **Undo for renames and flattens**, single or batch (Utilities > Undo Last Operation).
- **Batch Processing** (File Operations > 7) with a folder queue, preview, confirmation, progress and a per-folder results list.
- **New look**: framed header, single-key menus, a themed directory browser, progress bars and a summary card after every operation.
- **Quiet by default**; `--verbose` brings back the per-file detail.
- Many screens that used to flash past and vanish now wait for a key.

### Added
- **Undo for renames and flattens**: Rename Files, Remove Dashes, Fix Bracket Spacing, Flatten and their batch versions
  record every change in an undo log (one per operation; a batch is one operation) and print how many changes were recorded.
  Utilities > Undo Last Operation (and the granular-controls entry, which called a function that did not exist) puts them back,
  List Undo Operations shows each operation by name with its file count, and `--undo-organize [ID]` accepts any logged
  operation. Dry runs and `Undo System: off` record nothing; duplicate deletion and image conversion are not recorded.
- **Batch Processing and Automated Workflows are reachable** from File Operations (7 and 8); both were previously unreachable
  from the menu. Batch builds a folder queue with live video counts (add with the browser, add every subfolder that has videos,
  or type a path), previews when dry run is on, asks for confirmation before changing files, shows a per-folder header with an
  overall progress bar, and ends with a per-folder Results list. Cancelling returns straight to the menu. Workflows also confirm
  before running and show the operation banner and summary card. `vmgr batch` keeps reading one directory per line when input
  is piped.
- **Batch Find Duplicates** (report only, per folder).
- **Menu redesign**: a framed header with a status strip (dry-run state and the selected folder), compact one-line menu items
  with colored key chips and dimmed descriptions, on/off dots for toggles, and grouped sections. New `lib/theme.sh` holds the
  shared helpers (`ui_title`, `ui_item`, `ui_item_toggle`, `ui_kv`, `ui_section`, ...).
- Menus take a single keypress (no Enter); `Esc` goes back, arrow keys are ignored, and end of input leaves the menu instead
  of looping. Sub-screens and prompts share the look: `show_screen`, `ui_confirm` (single-key y/n; Enter takes the default,
  Esc means no), `ui_ask` for text, `ui_pause` (any key). `ask_yes_no` / `pause_for_key` in `core.sh` fall back to plain
  prompts when `theme.sh` is not loaded.
- **Progress and results**: operations open with a `▶ Name` banner (with a DRY RUN badge) and close with a summary card whose
  title reflects success, a dry run, or the error count, listing only the non-zero statistics and the duration. Rename-style
  loops, duplicate hashing, organize and undo show an in-place progress bar (terminal only) and compact `old → new` pairs; the
  subtitle run's per-file header is a compact `▶ name [3/10] ETA 2m5s` with a bar. Everything falls back to the previous
  output when `theme.sh` is not loaded.
- 256-color palette when the terminal supports it. `NO_COLOR` / `TERM=dumb` print no escape codes, and a non-UTF-8 locale
  (or the linux console) uses ASCII glyphs.
- **Directory browser rewrite** (`lib/browser.sh`, moved out of `ui.sh`): arrow-key navigation (↑↓ move, → open, Enter choose
  the highlighted folder, ←/Backspace up, PgUp/PgDn, Home/End), in-place repainting, scrolling for long lists, a two-column
  layout with a live preview of the highlighted folder, and a framed header with counts and hidden-folder state. Narrow
  terminals (<70 cols) show one column. Shortcuts: `S`/Space choose the `Location:`, `~` home, `-` previous directory, `R`
  recent directories (`~/.video-manager-recent-dirs`), `.` hidden folders, `T` type a path with Tab completion, `F` refresh.
  Directory listings are cached per folder (validated by mtime). Symlinks and Windows junctions are not listed (use `T`). It
  redraws without forking subprocesses and paints once for a burst of keys (60 queued keypresses: 6.0s to 0.4s). It starts in
  your most recent folder, or on a first run in `~/Videos`, `~/Movies` or your Windows `Videos` folder under WSL, and tells you
  to press `T` when it opens on an empty folder. It falls back to a plain prompt when stdin/stdout is not a terminal.
- `--verbose` flag (`-q`/`--quiet` still accepted).

### Changed
- **Quiet by default**: verbose output is off, so the per-file intermediate steps ("After dash removal", ...) no longer bury the
  before/after results. Use `--verbose` or Settings > Toggle Verbose Output; a saved config keeps whatever it stored.
- The "Loading ... modules" line no longer prints before `--help` and the menu.
- Duplicate reports are written to `~/.video-manager-logs/duplicate-reports/<folder>_<timestamp>/` instead of a
  `_duplicate_report_*` folder inside the scanned collection (still the fallback if the logs directory is not writable). A
  scan that finds nothing leaves no empty report folder behind. Duplicate groups print as
  `Group 1 · 3 copies · 2.9MiB each` with keep/extra lines and paths relative to the scanned folder (the full hash stays in
  the report file), and sizes show units.
- Duplicate scans are sorted, so the copy that is kept is always the first alphabetically.
- Dry runs report how many files *would* be renamed.
- Subtitle settings choose the model and format with a single keypress; the remaining old-style screens (subtitle filters,
  catalog settings and search, organize settings, filename test, whisper install help) use the themed rows and sections.

### Fixed
- Screens that flashed past and vanished now wait for a key: Supported Extensions, System Information, Last 50 Log Entries,
  Undo History, the Whisper check, the duplicates report and dry run, catalog list/duplicates, list undo operations,
  List/Delete Profiles, catalog and filter settings, and error exits such as an empty mount point or a missing `jq`.
- Each operation reports its own statistics: `start_operation` resets the counters, so an Apply step no longer inherits the dry
  run's numbers, and the Apply step runs with dry run off so its banner and card no longer say dry run.
- Log messages wipe a live progress bar first, so a stale `Processing ███ 66%` row no longer stays on screen.
- A mistyped menu key flashes "Invalid option" once and redraws; it was printed twice and needed an extra keypress.
- The Whisper check runs the command and reports a broken install in one line instead of printing a Python traceback.
- **Browser paths**: going into a folder from `/` produced `//mnt/...`; leading `//` is now collapsed.
- **Destructive-op prompt**: `grep -c ... || echo 0` yielded `0\n0` when nothing matched, printing
  `[[: 0 0: syntax error` before "Proceed?". The prompt also now explains when videos exist only in subfolders (Rename and
  similar operations only look at files directly in the folder).
- **Reddit downloads without API credentials**: Reddit now returns HTTP 403 for unauthenticated `.json` requests. Without
  `~/.vmgr-reddit.conf` the downloader now uses the public RSS feed instead (images, gifs, direct video links, and `v.redd.it`
  videos resolved through the DASH manifest and muxed with audio). With credentials it still uses the OAuth API.
- HTTP 429 rate limiting is waited out using the `Retry-After` / `X-Ratelimit-Reset` headers (up to `REDDIT_MAX_RETRIES`
  times, at most `REDDIT_MAX_WAIT` seconds each) instead of failing.
- Failures now report the real HTTP status and a plain-language reason instead of a generic "Failed to fetch" message.
- A page with no downloadable media no longer ends the run while more pages remain.
- **Reddit galleries**: with API credentials every valid image in a gallery (including crossposted galleries) is downloaded
  from its original `i.redd.it` file. The RSS feed does not list gallery images, so without credentials galleries are skipped
  and a summary says how many.

### Documentation
- User guide and quick reference cover the directory browser keys, batch processing, undo, the Reddit downloader (credentials,
  RSS fallback, galleries), `--verbose`, and where duplicate reports go.

---

## [1.3.0] - 2025-12-23

### Major Architectural Transformation

This release represents a **complete refactoring** of the video manager from a monolithic script to a clean, modular architecture.

### Added

- **Modular Architecture** - Split into 12 independent, testable modules:
  - **Phase 1 - Foundation** (896 lines)
    - `lib/core.sh` - Core initialization and constants
    - `lib/platform.sh` - Cross-platform compatibility
    - `lib/logging.sh` - Logging and progress tracking
    - `lib/config.sh` - Configuration management
  - **Phase 2 - Core Features** (1,942 lines)
    - `lib/utils.sh` - Utility functions and file type detection
    - `lib/file-ops.sh` - File operations and renaming
    - `lib/duplicates.sh` - Duplicate file detection
    - `lib/organize.sh` - File organization and undo system
  - **Phase 3 - Advanced Features** (2,024 lines)
    - `lib/subtitles.sh` - Whisper AI subtitle generation
    - `lib/catalog.sh` - Multi-drive catalog system
    - `lib/batch.sh` - Batch processing and workflows
    - `lib/ui.sh` - Interactive menu system (1,577 lines)

- **Comprehensive Test Suite** - `test-modules.sh` with 26 tests (100% pass rate)
- **Enhanced Tab Completion** - Updated for all commands including organize operations
- **Improved Documentation** - Added modularization progress tracking

### Changed

- **Main Script Size** - Reduced from 6,590 lines to 465 lines (93% reduction)
- **Architecture** - Clean separation of concerns with documented dependencies
- **Maintainability** - Each module focused on single responsibility
- **Entry Point** - Main script now loads modules and orchestrates execution

### Fixed

- Tab completion now includes all organize commands (`--organize`, `--organize-target`, `--organize-search`, `--undo-organize`, `--list-undo`)
- Module loading with proper error handling
- All functionality preserved from previous versions

### Technical Details

**Metrics:**
- Main script: 6,590 → 465 lines (93% reduction)
- Total modules: 4,869 lines across 12 files
- Test coverage: 100% (26/26 tests passing)
- Modules completed: 12/12 (100%)

**Benefits:**
- Better maintainability
- Easier testing
- Clear code organization
- Simpler to extend
- Reduced complexity

**Preserved Functionality:**
- All CLI commands working
- Interactive menu fully functional
- Organize/undo operations working
- Subtitle generation working
- All original features intact

### Migration Notes

For users upgrading from v1.2.0:
- No breaking changes - all commands work exactly as before
- Legacy versions preserved as backups:
  - `video-manager-ultimate-legacy.sh` (original)
  - `video-manager-ultimate-monolithic.sh` (pre-refactor)
- Tab completion may need to be re-sourced: `source ~/.bash_completion.d/vmgr`

---

## [1.2.0] - 2025-11-08

### Added

- Subtitle generation with Whisper AI
- Multiple Whisper models support (tiny, base, small, medium, large)
- GPU acceleration for subtitle generation
- Parallel processing (1-8 workers)
- Speaker diarization support
- Auto-punctuation and editing
- Recursive directory scanning for subtitles
- File organization by subfolder names
- Undo/rollback functionality for organize operations
- Operation logging and history
- Configurable default paths for organize

### Enhanced

- Interactive menu system with color-coded output
- Comprehensive logging with timestamps
- Improved error handling
- Cross-platform compatibility (Linux, macOS, Windows, WSL)

---

## [1.1.0] - 2025-11-02

### Added

- Initial release
- File renaming with bracket notation
- Directory flattening
- Duplicate detection (SHA-256 hash-based)
- Batch processing
- Dry run mode
- Interactive menu system
- Command-line interface
- Tab completion support
- Installation script

### Features

- Cross-platform support (Linux/WSL)
- Color-coded output
- Real-time progress indicators
- Conflict resolution
- Path validation
- Comprehensive logging

---

## [1.0.0] - October 2025

- Initial release: bracket renaming, directory flattening, duplicate detection, batch processing

## Development Timeline

- **2026-10-18** - v1.6.0 - Multi-drive catalog, Reddit API setup, Reddit downloader fixes
- **2026-10-18** - v1.5.0 - Undoable duplicate trash, Whisper filler cleanup, batch subtitles
- **2026-10-18** - v1.4.0 - New interface, undo for renames and flattens, batch processing
- **2025-12-23** - v1.3.0 - Modular architecture complete (~10.6 hours of refactoring)
- **2025-11-08** - v1.2.0 - Subtitle and organize features added
- **2025-11-02** - v1.1.0 - Initial release

---

## Links

- [Installation Guide](docs/INSTALLATION-GUIDE.md)
- [Tab Completion Guide](docs/TAB-COMPLETION.md)
