#!/usr/bin/env bash
# Integration tests for `music` (organize audio by tags) and tag cataloging.
# Needs ffmpeg/ffprobe to build real tagged files; skipped without them.

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh"
load_vmgr_core
load_module_under_test "utils.sh"
load_module_under_test "file-ops.sh"
load_module_under_test "duplicates.sh"
load_module_under_test "theme.sh"
load_module_under_test "organize.sh"
load_module_under_test "music.sh"
load_module_under_test "plan.sh"
load_module_under_test "auto.sh"
load_module_under_test "catalog.sh"
source "$LIB_DIR/logging.sh"
LOG_FILE=/dev/null

if ! command -v ffmpeg >/dev/null 2>&1 || ! command -v ffprobe >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
    test_music_needs_ffmpeg_and_jq() { assert_equals "1" "1" "music tests skipped (ffmpeg or jq missing)"; }
    return 0 2>/dev/null || exit 0
fi

_strip() { sed 's/\x1b\[[0-9;]*m//g'; }

# _mk FILE [key=value ...]: a one-second tagged audio file
_mk() {
    local f="$1" kv; shift
    local -a args=()
    for kv in "$@"; do args+=(-metadata "$kv"); done
    mkdir -p "$(dirname "$f")"
    ffmpeg -loglevel error -y -f lavfi -i sine=d=1 "${args[@]}" "$f" </dev/null
}

_setup() {
    TEST_TMPDIR="$(mktemp -d)"
    LIB="$TEST_TMPDIR/lib"
    UNDO_LOG_DIR="$TEST_TMPDIR/undo"; LOG_DIR="$TEST_TMPDIR/logs"
    MUSIC_PATTERN="{albumartist}/{album}/{track} - {title}"; MUSIC_DEST=""
    DRY_RUN=false; VERBOSE=false; UNDO_CURRENT_LOG=""; ENABLE_UNDO=true
    reset_statistics
    _mk "$LIB/dl/a/1.mp3" artist=Bjork album=Debut title="Human Behaviour" track=1/12
    _mk "$LIB/dl/a/2.mp3" artist=Bjork album=Debut title="Venus as a Boy" track=2/12
    touch "$LIB/dl/a/folder.jpg"
    _mk "$LIB/dl/c/a.mp3" artist="AC/DC" album="Now 5" title="Thunderstruck" track=1
    _mk "$LIB/dl/c/b.mp3" artist=Blur album="Now 5" title="Song 2" track=2
    _mk "$LIB/dl/raw/none.mp3"
}
_teardown() { [[ -n "$TEST_TMPDIR" && -d "$TEST_TMPDIR" ]] && rm -rf "$TEST_TMPDIR"; }

test_music_report_only_moves_nothing() {
    _setup
    local out; out=$(music_organize "$LIB" false 2>&1 | _strip)
    assert_contains "Bjork/Debut/01 - Human Behaviour.mp3" "$out" "music: plan lists the target"
    assert_contains "4 to move" "$out" "music: counts the moves"
    assert_contains "1 without tags" "$out" "music: untagged counted"
    assert_contains "Report only" "$out" "music: says it is a report"
    assert_file_exists "$LIB/dl/a/1.mp3" "music: report leaves files alone"
    _teardown
}

test_music_apply_moves_files_and_cover() {
    _setup
    music_organize "$LIB" true >/dev/null 2>&1
    assert_file_exists "$LIB/Bjork/Debut/01 - Human Behaviour.mp3" "music: album file moved"
    assert_file_exists "$LIB/Bjork/Debut/folder.jpg" "music: cover image follows the album"
    assert_file_not_exists "$LIB/dl/a/1.mp3" "music: source gone"
    assert_file_exists "$LIB/dl/raw/none.mp3" "music: untagged file untouched"
    assert_equals "0" "$([[ -d "$LIB/dl/a" ]] && echo 1 || echo 0)" "music: emptied folder removed"
    _teardown
}

test_music_mixed_artists_become_various_artists() {
    _setup
    music_organize "$LIB" true >/dev/null 2>&1
    assert_file_exists "$LIB/Various Artists/Now 5/01 - Thunderstruck.mp3" "music: compilation grouped"
    assert_file_exists "$LIB/Various Artists/Now 5/02 - Song 2.mp3" "music: compilation second track"
    _teardown
}

test_music_dry_run_apply_moves_nothing() {
    _setup
    DRY_RUN=true
    music_organize "$LIB" true >/dev/null 2>&1
    assert_file_exists "$LIB/dl/a/1.mp3" "music: --dry-run --apply leaves files alone"
    _teardown
}

test_music_second_run_finds_everything_in_place() {
    _setup
    music_organize "$LIB" true >/dev/null 2>&1
    local out; out=$(music_organize "$LIB" true 2>&1 | _strip)
    assert_contains "0 to move, 4 already in place" "$out" "music: idempotent"
    _teardown
}

test_music_collision_is_skipped_not_overwritten() {
    _setup
    _mk "$LIB/dl/raw/dup.mp3" artist=Bjork album=Debut title="Human Behaviour" track=1
    local out; out=$(music_organize "$LIB" true 2>&1 | _strip)
    assert_contains "1 conflicts" "$out" "music: collision reported"
    assert_file_exists "$LIB/dl/raw/dup.mp3" "music: the colliding file stays where it was"
    _teardown
}

test_music_dest_builds_a_separate_library() {
    _setup
    MUSIC_DEST="$TEST_TMPDIR/Library"
    music_organize "$LIB" true >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/Library/Bjork/Debut/02 - Venus as a Boy.mp3" "music: --music-dest"
    _teardown
}

test_music_undo_puts_everything_back() {
    _setup
    start_operation "Organize Music" >/dev/null 2>&1
    music_organize "$LIB" true >/dev/null 2>&1
    end_operation >/dev/null 2>&1
    undo_organize_operation >/dev/null 2>&1
    assert_file_exists "$LIB/dl/a/1.mp3" "music undo: file restored"
    assert_file_exists "$LIB/dl/a/folder.jpg" "music undo: cover restored"
    assert_equals "0" "$([[ -d "$LIB/Bjork" ]] && echo 1 || echo 0)" "music undo: created folders removed"
    _teardown
}

test_music_catalog_stores_tags_and_search_finds_them() {
    _setup
    CATALOG_DB="$TEST_TMPDIR/catalog.json"; CATALOG_DRIVES_DB="$TEST_TMPDIR/drives.json"
    CATALOG_VIDEOS=true; CATALOG_IMAGES=true; CATALOG_AUDIO=true
    CATALOG_INCLUDE_METADATA=true; CATALOG_INCLUDE_HASH=false; CATALOG_OFFLINE_RETENTION=90
    local mp; mp="$(cd "$LIB" && pwd -P)"
    catalog_mount_point() { echo "$mp"; }
    catalog_drive "$LIB" >/dev/null 2>&1
    local rec; rec=$(jq -c 'select(.filename=="2.mp3")' <(grep '^{"video_id"' "$CATALOG_DB" | sed 's/,$//'))
    assert_contains '"artist":"Bjork"' "$rec" "catalog: artist stored"
    assert_contains '"track":2' "$rec" "catalog: track stored"
    assert_contains '"album":"Debut"' "$rec" "catalog: album stored"
    local out; out=$(search_catalog "venus as" all 2>&1 | _strip)
    assert_contains "Bjork - Venus as a Boy (Debut)" "$out" "catalog search: finds a title and shows the tags"
    out=$(search_catalog "thunderstruck" audio 2>&1 | _strip)
    assert_contains "1 match" "$out" "catalog search: title match"
    _teardown
}

test_music_catalog_rescan_fills_in_tags_for_old_audio_records() {
    _setup
    CATALOG_DB="$TEST_TMPDIR/catalog.json"; CATALOG_DRIVES_DB="$TEST_TMPDIR/drives.json"
    CATALOG_VIDEOS=true; CATALOG_IMAGES=true; CATALOG_AUDIO=true
    CATALOG_INCLUDE_METADATA=false; CATALOG_INCLUDE_HASH=false; CATALOG_OFFLINE_RETENTION=90
    local mp; mp="$(cd "$LIB" && pwd -P)"
    catalog_mount_point() { echo "$mp"; }
    catalog_drive "$LIB" >/dev/null 2>&1
    CATALOG_INCLUDE_METADATA=true
    local out; out=$(catalog_drive "$LIB" 2>&1 | _strip)
    assert_contains "5 updated" "$out" "catalog: audio records without tags are probed again"
    out=$(catalog_drive "$LIB" 2>&1 | _strip)
    assert_contains "6 file(s) unchanged" "$out" "catalog: and then left alone"
    _teardown
}

# ── Offline plans (drive may be disconnected) ─────────────────────────────────

_catalog_setup() {
    CATALOG_DB="$TEST_TMPDIR/catalog.json"; CATALOG_DRIVES_DB="$TEST_TMPDIR/drives.json"
    CATALOG_VIDEOS=true; CATALOG_IMAGES=true; CATALOG_AUDIO=true
    CATALOG_INCLUDE_METADATA=true; CATALOG_INCLUDE_HASH=false; CATALOG_OFFLINE_RETENTION=90
    MP="$(cd "$LIB" && pwd -P)"
    catalog_mount_point() { echo "$MP"; }
    catalog_drive "$LIB" >/dev/null 2>&1
}

test_music_plan_works_with_the_drive_gone_and_apply_resumes() {
    _setup; _catalog_setup
    mv "$LIB" "$TEST_TMPDIR/away"                      # the NAS drops
    local plan="$TEST_TMPDIR/p.plan"
    local out; out=$(music_plan "$MP" "$plan" 2>&1 | _strip)
    assert_contains "4 to move" "$out" "plan: built from the catalog alone"
    assert_equals "5" "$(grep -vc '^#' "$plan")" "plan: 4 tracks plus the cover image"
    out=$(plan_apply "$plan" 2>&1 | _strip); local rc=$?
    assert_contains "not connected" "$out" "apply: refuses while the drive is gone"
    mv "$TEST_TMPDIR/away" "$LIB"                      # reconnected
    # simulate an earlier partial run: one move already done by hand
    mkdir -p "$LIB/Bjork/Debut"; mv "$LIB/dl/a/1.mp3" "$LIB/Bjork/Debut/01 - Human Behaviour.mp3"
    out=$(plan_apply "$plan" 2>&1 | _strip)
    assert_contains "already done 1" "$out" "apply: finished moves are recognized"
    assert_contains "Moved 4" "$out" "apply: the rest are moved"
    assert_file_exists "$LIB/Bjork/Debut/folder.jpg" "apply: cover image moved"
    assert_file_exists "$LIB/Various Artists/Now 5/02 - Song 2.mp3" "apply: compilation moved"
    out=$(plan_apply "$plan" 2>&1 | _strip)
    assert_contains "Moved 0, already done 5" "$out" "apply: a second run changes nothing"
    _teardown
}

test_music_apply_stops_cleanly_when_the_drive_drops_midway() {
    _setup; _catalog_setup
    local plan="$TEST_TMPDIR/p.plan"
    music_plan "$MP" "$plan" >/dev/null 2>&1
    # drop the drive after the first move: make the root vanish via a wrapper around mv
    local real_mv; real_mv="$(command -v mv)"
    local n=0
    mv() { "$real_mv" "$@"; local rc=$?; n=$((n+1)); [[ $n -eq 2 ]] && "$real_mv" "$LIB" "$TEST_TMPDIR/away"; return $rc; }
    local out; out=$(plan_apply "$plan" 2>&1 | _strip)
    unset -f mv
    assert_contains "dropped partway" "$out" "apply: reports the drop"
    assert_contains "not attempted" "$out" "apply: says how many are left"
    mv "$TEST_TMPDIR/away" "$LIB"
    out=$(plan_apply "$plan" 2>&1 | _strip)
    assert_contains "Plan complete" "$out" "apply: resuming finishes the plan"
    assert_file_exists "$LIB/Bjork/Debut/02 - Venus as a Boy.mp3" "apply: nothing lost across the drop"
    _teardown
}

test_video_rename_plan_from_catalog() {
    _setup
    RENAME_PATTERN=snake_case; NORMALIZE_DATES=false; TIDY_NAMES=false
    mkdir -p "$LIB/vids"; touch "$LIB/vids/My Video One.mp4" "$LIB/vids/already_fine.mp4"
    _catalog_setup
    local plan="$TEST_TMPDIR/r.plan"
    mv "$LIB" "$TEST_TMPDIR/away"
    plan_video_rename "$MP/vids" "$plan" >/dev/null 2>&1
    assert_contains "My Video One.mp4" "$(cat "$plan")" "rename plan: lists the file to rename"
    assert_not_contains "already_fine" "$(cat "$plan")" "rename plan: leaves a correct name alone"
    mv "$TEST_TMPDIR/away" "$LIB"
    plan_apply "$plan" >/dev/null 2>&1
    assert_file_exists "$LIB/vids/my_video_one.mp4" "rename plan: applied"
    _teardown
}

test_video_flatten_plan_handles_name_clashes() {
    _setup
    mkdir -p "$LIB/v/sub"; echo aaa > "$LIB/v/x.mp4"; echo bbbb > "$LIB/v/sub/x.mp4"; echo cc > "$LIB/v/sub/y.mp4"
    _catalog_setup
    local plan="$TEST_TMPDIR/f.plan"
    plan_video_flatten "$MP/v" "$plan" >/dev/null 2>&1
    assert_contains $'sub/x.mp4\tx (2).mp4' "$(cat "$plan")" "flatten plan: clash gets a new name"
    assert_contains $'sub/y.mp4\ty.mp4' "$(cat "$plan")" "flatten plan: plain move"
    plan_apply "$plan" >/dev/null 2>&1
    assert_file_exists "$LIB/v/x (2).mp4" "flatten plan: applied"
    assert_file_exists "$LIB/v/sub" "flatten plan: subfolder left in place"
    _teardown
}

# ── auto: the unattended pipeline ─────────────────────────────────────────────

_auto_setup() {
    _setup
    PLAN_DIR="$TEST_TMPDIR/plans"; AUTO_TASKS=music; AUTO_WAIT=0; AUTO_ATTEMPTS=2
    CATALOG_DB="$TEST_TMPDIR/catalog.json"; CATALOG_DRIVES_DB="$TEST_TMPDIR/drives.json"
    CATALOG_VIDEOS=true; CATALOG_IMAGES=true; CATALOG_AUDIO=true
    CATALOG_INCLUDE_METADATA=true; CATALOG_INCLUDE_HASH=false; CATALOG_OFFLINE_RETENTION=90
    MP="$(cd "$LIB" && pwd -P)"
    catalog_mount_point() { echo "$MP"; }
}

test_auto_catalogs_plans_applies_and_archives_the_plan() {
    _auto_setup
    auto_run "$LIB" >/dev/null 2>&1; local rc=$?
    assert_equals "0" "$rc" "auto: succeeds"
    assert_file_exists "$LIB/Bjork/Debut/01 - Human Behaviour.mp3" "auto: files organized"
    assert_equals "1" "$(ls "$PLAN_DIR/done" | wc -l | tr -d ' ')" "auto: finished plan archived"
    assert_equals "0" "$(ls "$PLAN_DIR/pending" | wc -l | tr -d ' ')" "auto: nothing left pending"
    local out; out=$(search_catalog "venus" all 2>&1 | _strip)
    assert_contains "Venus as a Boy" "$out" "auto: catalog refreshed after the moves"
    out=$(auto_run "$LIB" 2>&1 | _strip)
    assert_contains "nothing to do" "$out" "auto: a second run finds nothing"
    assert_equals "1" "$(ls "$PLAN_DIR/done" | wc -l | tr -d ' ')" "auto: no empty plan archived"
    _teardown
}

test_auto_offline_drive_exits_2_and_does_nothing() {
    _auto_setup
    mv "$LIB" "$TEST_TMPDIR/away"
    auto_run "$LIB" >/dev/null 2>&1; local rc=$?
    assert_equals "2" "$rc" "auto: offline drive returns 2"
    _teardown
}

test_auto_resumes_a_pending_plan_from_an_earlier_run() {
    _auto_setup
    catalog_drive "$LIB" >/dev/null 2>&1
    mkdir -p "$PLAN_DIR/pending"
    music_plan "$LIB" "$PLAN_DIR/pending/music-old.plan" >/dev/null 2>&1
    AUTO_TASKS=""                                         # only the resume step
    auto_run "$LIB" >/dev/null 2>&1; local rc=$?
    assert_equals "0" "$rc" "auto: resume succeeds"
    assert_file_exists "$LIB/Bjork/Debut/02 - Venus as a Boy.mp3" "auto: pending plan applied"
    assert_file_exists "$PLAN_DIR/done/music-old.plan" "auto: and archived"
    _teardown
}

test_auto_dry_run_plans_but_moves_nothing() {
    _auto_setup
    catalog_drive "$LIB" >/dev/null 2>&1      # a dry run plans from the existing catalog
    DRY_RUN=true
    auto_run "$LIB" >/dev/null 2>&1
    assert_file_exists "$LIB/dl/a/1.mp3" "auto --dry-run: nothing moved"
    assert_equals "1" "$(ls "$PLAN_DIR/dryrun" | wc -l | tr -d ' ')" "auto --dry-run: plan left for review"
    assert_equals "0" "$(ls "$PLAN_DIR/pending" | wc -l | tr -d ' ')" "auto --dry-run: nothing left that a real run would apply"
    _teardown
}

test_auto_one_run_at_a_time() {
    _auto_setup
    mkdir -p "$PLAN_DIR/auto.lock"; echo $$ > "$PLAN_DIR/auto.lock/pid"
    local out; out=$(auto_run "$LIB" 2>&1 | _strip)
    assert_contains "already in progress" "$out" "auto: refuses a second concurrent run"
    assert_file_exists "$LIB/dl/a/1.mp3" "auto: and does nothing"
    _teardown
}

# ── accent-insensitive search ────────────────────────────────────────────────

test_catalog_search_ignores_accents() {
    _setup
    _mk "$LIB/acc/x.mp3" artist="Björk" album="Vespertine" title="Hidden Place"
    _mk "$LIB/acc/y.mp3" artist="Mötley Crüe" album="Dr. Feelgood" title="Kickstart My Heart"
    _mk "$LIB/acc/z.mp3" artist="Beyoncé" album="Lemonade" title="Formation"
    CATALOG_DB="$TEST_TMPDIR/catalog.json"; CATALOG_DRIVES_DB="$TEST_TMPDIR/drives.json"
    CATALOG_VIDEOS=true; CATALOG_IMAGES=true; CATALOG_AUDIO=true
    CATALOG_INCLUDE_METADATA=true; CATALOG_INCLUDE_HASH=false; CATALOG_OFFLINE_RETENTION=90
    MP="$(cd "$LIB" && pwd -P)"; catalog_mount_point() { echo "$MP"; }
    catalog_drive "$LIB" >/dev/null 2>&1
    local out
    out=$(search_catalog "bjork" all 2>&1 | _strip);          assert_contains "Hidden Place" "$out" "search: bjork finds Björk"
    out=$(search_catalog "BJÖRK" all 2>&1 | _strip);          assert_contains "Hidden Place" "$out" "search: accented, upper-case query"
    out=$(search_catalog "motley crue" all 2>&1 | _strip);    assert_contains "Kickstart" "$out" "search: Mötley Crüe"
    out=$(search_catalog "beyonce" all 2>&1 | _strip);        assert_contains "Formation" "$out" "search: Beyoncé"
    out=$(search_catalog "dr. feelgood" all 2>&1 | _strip);   assert_contains "1 match" "$out" "search: punctuation in the term"
    out=$(search_catalog "AC/DC" all 2>&1 | _strip);          assert_contains "Thunderstruck" "$out" "search: slash in the term"
    _teardown
}

test_music_files_with_misdecoded_tags_are_skipped_and_reported() {
    _setup
    _mk "$LIB/bad/1.mp3" artist=Bjork album=$'\xc3\xbf\xe5\x8f\xbe\xe6\xa4\x80' title="Song" track=1
    local out; out=$(music_organize "$LIB" true 2>&1 | _strip)
    assert_contains "1 with unreadable tags" "$out" "music: garbled tags counted"
    assert_file_exists "$LIB/bad/1.mp3" "music: and the file stays where it is"
    _teardown
}

test_drive_check_gives_up_on_a_hung_mount() {
    _setup
    _hang() { sleep 30; }
    PLAN_LISTER=_hang
    local t0=$SECONDS
    _plan_drive_online "$LIB" 1; local rc=$?
    local took=$(( SECONDS - t0 ))
    unset PLAN_LISTER
    assert_equals "1" "$rc" "drive check: a hung listing counts as offline"
    assert_equals "1" "$(( took <= 3 ))" "drive check: gives up within the limit (took ${took}s)"
    _plan_drive_online "$LIB" 5; assert_equals "0" "$?" "drive check: a healthy folder is online"
    _teardown
}

test_music_one_spelling_per_album_whatever_the_capitalization() {
    _setup
    _mk "$LIB/cap/1.mp3" artist="Andrew Weatherall" album="A Pox On The Pioneers" title="One" track=1
    _mk "$LIB/cap/2.mp3" artist="Andrew Weatherall" album="A Pox On The Pioneers" title="Two" track=2
    _mk "$LIB/cap/3.mp3" artist="andrew weatherall" album="A Pox on the Pioneers" title="Three" track=3
    music_organize "$LIB" true >/dev/null 2>&1
    assert_equals "1" "$(find "$LIB" -maxdepth 2 -ipath '*weatherall/a pox*' -type d | wc -l | tr -d ' ')" "music: one album folder, not two"
    assert_file_exists "$LIB/Andrew Weatherall/A Pox On The Pioneers/03 - Three.mp3" "music: the common spelling wins"
    _teardown
}

test_auto_does_not_hash_and_leaves_a_nohash_catalog_unchanged() {
    _auto_setup
    CATALOG_INCLUDE_HASH=true                 # the normal default
    catalog_mount_point() { echo "$MP"; }
    CATALOG_INCLUDE_HASH=false catalog_drive "$LIB" >/dev/null 2>&1
    CATALOG_INCLUDE_HASH=true
    local out; out=$(auto_run "$LIB" 2>&1 | _strip)
    assert_not_contains "updated" "$out" "auto: a catalog scanned without hashes is not rescanned for hashes"
    _teardown
}

_rename_plan() { # DIR PLAN: rename old.mp4 to new.mp4
    printf '# source-root: %s\n# dest-root: %s\n# type: rename\n# cleanup-empty: no\nold.mp4\tnew.mp4\n' "$1" "$1" > "$2"
}

test_rename_plan_brings_subtitles_along() {
    _auto_setup
    mkdir -p "$TEST_TMPDIR/p"; touch "$TEST_TMPDIR/p/old.mp4" "$TEST_TMPDIR/p/old.en.srt"
    _rename_plan "$TEST_TMPDIR/p" "$TEST_TMPDIR/r.plan"
    plan_apply "$TEST_TMPDIR/r.plan" >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/p/new.mp4" "rename plan: video renamed"
    assert_file_exists "$TEST_TMPDIR/p/new.en.srt" "rename plan: subtitles follow"
    _teardown
}

test_flatten_plan_brings_subtitles_along() {
    _auto_setup
    mkdir -p "$TEST_TMPDIR/p/a" "$TEST_TMPDIR/p/b"
    touch "$TEST_TMPDIR/p/a/one.mp4" "$TEST_TMPDIR/p/a/one.srt" "$TEST_TMPDIR/p/b/one.mp4" "$TEST_TMPDIR/p/b/one.srt"
    printf '# source-root: %s\n# dest-root: %s\n# type: flatten\n# cleanup-empty: no\na/one.mp4\tone.mp4\nb/one.mp4\tone (2).mp4\n' \
        "$TEST_TMPDIR/p" "$TEST_TMPDIR/p" > "$TEST_TMPDIR/f.plan"
    plan_apply "$TEST_TMPDIR/f.plan" >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/p/one.srt" "flatten plan: subtitles follow"
    assert_file_exists "$TEST_TMPDIR/p/one (2).srt" "flatten plan: and take the video's new name"
    _teardown
}

test_auto_dry_run_keeps_a_pending_plan() {
    _auto_setup
    mkdir -p "$PLAN_DIR/pending" "$TEST_TMPDIR/p"; touch "$TEST_TMPDIR/p/old.mp4"
    _rename_plan "$TEST_TMPDIR/p" "$PLAN_DIR/pending/r.plan"
    AUTO_TASKS=""; DRY_RUN=true
    auto_run "$LIB" >/dev/null 2>&1
    DRY_RUN=false
    assert_file_exists "$PLAN_DIR/pending/r.plan" "auto --dry-run: pending plan is still pending"
    assert_file_exists "$TEST_TMPDIR/p/old.mp4" "auto --dry-run: and not applied"
    _teardown
}

test_auto_does_not_call_a_blocked_plan_done() {
    _auto_setup
    mkdir -p "$PLAN_DIR/pending" "$TEST_TMPDIR/p"; touch "$TEST_TMPDIR/p/old.mp4" "$TEST_TMPDIR/p/new.mp4"
    _rename_plan "$TEST_TMPDIR/p" "$PLAN_DIR/pending/r.plan"
    AUTO_TASKS=""
    auto_run "$LIB" >/dev/null 2>&1; local rc=$?
    assert_equals "1" "$rc" "auto: blocked moves are not a success"
    assert_file_exists "$PLAN_DIR/blocked/r.plan" "auto: blocked plan kept apart"
    assert_file_not_exists "$PLAN_DIR/done/r.plan" "auto: blocked plan is not done"
    _teardown
}

test_music_dest_does_not_redirect_a_rename_plan() {
    _setup
    mkdir -p "$TEST_TMPDIR/p"; touch "$TEST_TMPDIR/p/old.mp4"
    _rename_plan "$TEST_TMPDIR/p" "$TEST_TMPDIR/r.plan"
    MUSIC_DEST="$TEST_TMPDIR/music"
    plan_apply "$TEST_TMPDIR/r.plan" >/dev/null 2>&1
    MUSIC_DEST=""
    assert_file_exists "$TEST_TMPDIR/p/new.mp4" "plan-apply: a video stays in its folder with --music-dest set"
    _teardown
}
