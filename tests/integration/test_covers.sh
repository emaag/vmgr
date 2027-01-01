#!/usr/bin/env bash
# Integration tests for check_cover_art in lib/covers.sh

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh"
load_vmgr_core
load_module_under_test "utils.sh"
load_module_under_test "covers.sh"

_setup() {
    TEST_TMPDIR="$(mktemp -d)"
    LOG_DIR="$TEST_TMPDIR/logs"
    COVER_FILENAMES="folder.jpg"; COVER_CASE_INSENSITIVE=true; COVER_LEAF_ONLY=true
    COVER_REQUIRE_VIDEOS=false; COVER_SHOW_PRESENT=false; COVER_REPORT_FILE=""
    mkdir -p "$TEST_TMPDIR/Cat/Has" "$TEST_TMPDIR/Cat/Lacks" "$TEST_TMPDIR/Cat/Upper"
    touch "$TEST_TMPDIR/Cat/Has/folder.jpg" "$TEST_TMPDIR/Cat/Upper/FOLDER.JPG"
    touch "$TEST_TMPDIR/Cat/Lacks/a.mp4"
}
_teardown() { [[ -n "$TEST_TMPDIR" && -d "$TEST_TMPDIR" ]] && rm -rf "$TEST_TMPDIR"; }

test_covers_reports_missing_leaf() {
    _setup
    local out; out=$(check_cover_art "$TEST_TMPDIR" 2>&1)
    assert_contains "Cat/Lacks" "$out" "covers: missing leaf listed"
    assert_contains "2 with a cover, 1 missing" "$out" "covers: counts (case-insensitive match)"
    _teardown
}

test_covers_skips_container_by_default() {
    _setup
    local out; out=$(check_cover_art "$TEST_TMPDIR" 2>&1)
    assert_not_contains "  $TEST_TMPDIR/Cat"$'\n' "$out" "covers: container folder not reported"
    _teardown
}

test_covers_all_folders_includes_containers() {
    _setup
    COVER_LEAF_ONLY=false
    local out; out=$(check_cover_art "$TEST_TMPDIR" 2>&1)
    assert_contains "3 missing" "$out" "covers: root, Cat and Lacks missing"
    _teardown
}

test_covers_case_sensitive() {
    _setup
    COVER_CASE_INSENSITIVE=false
    local out; out=$(check_cover_art "$TEST_TMPDIR" 2>&1)
    assert_contains "1 with a cover, 2 missing" "$out" "covers: FOLDER.JPG not matched when case-sensitive"
    _teardown
}

test_covers_alternate_names() {
    _setup
    touch "$TEST_TMPDIR/Cat/Lacks/cover.jpg"
    COVER_FILENAMES="folder.jpg, cover.jpg"
    local out; out=$(check_cover_art "$TEST_TMPDIR" 2>&1)
    assert_contains "3 with a cover, 0 missing" "$out" "covers: any listed name counts"
    _teardown
}

test_covers_videos_only() {
    _setup
    mkdir -p "$TEST_TMPDIR/Cat/Empty"
    COVER_REQUIRE_VIDEOS=true
    local out; out=$(check_cover_art "$TEST_TMPDIR" 2>&1)
    assert_contains "Checked 1 folder: 0 with a cover, 1 missing" "$out" "covers: only folders holding videos checked"
    _teardown
}

test_covers_report_file() {
    _setup
    COVER_REPORT_FILE="$TEST_TMPDIR/missing.txt"
    check_cover_art "$TEST_TMPDIR" >/dev/null 2>&1
    assert_equals "$TEST_TMPDIR/Cat/Lacks" "$(cat "$COVER_REPORT_FILE")" "covers: report file lists missing folder"
    _teardown
}

# ── Creating covers (needs ffmpeg) ────────────────────────────────────────────

_have_ffmpeg() { command -v ffmpeg >/dev/null 2>&1 && command -v ffprobe >/dev/null 2>&1; }

_make_setup() {
    _setup
    COVER_MAKE=true; COVER_FRAME_PERCENT=10; COVER_WIDTH=640; COVER_QUALITY=3; DRY_RUN=false
    mkdir -p "$TEST_TMPDIR/Make/Plain" "$TEST_TMPDIR/Make/Png" "$TEST_TMPDIR/Make/Empty"
    ffmpeg -v error -y -f lavfi -i testsrc=duration=10:size=1280x720:rate=10 "$TEST_TMPDIR/Make/Plain/scene.mp4" </dev/null
    ffmpeg -v error -y -f lavfi -i testsrc=duration=1:size=300x200:rate=1 -frames:v 1 "$TEST_TMPDIR/Make/Png/folder.png" </dev/null
    echo note > "$TEST_TMPDIR/Make/Empty/notes.txt"
}

test_covers_make_creates_from_video_frame() {
    if ! _have_ffmpeg; then assert_equals "1" "1" "covers make: skipped (no ffmpeg)"; return; fi
    _make_setup
    check_cover_art "$TEST_TMPDIR/Make" >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/Make/Plain/folder.jpg" "covers make: cover created from the video"
    local w; w=$(ffprobe -v error -show_entries stream=width -of csv=p=0 "$TEST_TMPDIR/Make/Plain/folder.jpg" 2>/dev/null)
    assert_equals "640" "$w" "covers make: wide frame scaled down to COVER_WIDTH"
    _teardown
}

test_covers_make_converts_png_without_upscaling() {
    if ! _have_ffmpeg; then assert_equals "1" "1" "covers make: skipped (no ffmpeg)"; return; fi
    _make_setup
    check_cover_art "$TEST_TMPDIR/Make" >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/Make/Png/folder.jpg" "covers make: folder.png converted to folder.jpg"
    local w; w=$(ffprobe -v error -show_entries stream=width -of csv=p=0 "$TEST_TMPDIR/Make/Png/folder.jpg" 2>/dev/null)
    assert_equals "300" "$w" "covers make: a small image is not enlarged"
    assert_file_exists "$TEST_TMPDIR/Make/Png/folder.png" "covers make: the original png is kept"
    _teardown
}

test_covers_make_skips_folder_with_nothing_to_use() {
    if ! _have_ffmpeg; then assert_equals "1" "1" "covers make: skipped (no ffmpeg)"; return; fi
    _make_setup
    local out; out=$(check_cover_art "$TEST_TMPDIR/Make" 2>&1)
    assert_file_not_exists "$TEST_TMPDIR/Make/Empty/folder.jpg" "covers make: no cover invented without a source"
    assert_contains "nothing to make one from" "$out" "covers make: reports folders it could not fill"
    _teardown
}

test_covers_make_never_overwrites() {
    if ! _have_ffmpeg; then assert_equals "1" "1" "covers make: skipped (no ffmpeg)"; return; fi
    _make_setup
    echo keep > "$TEST_TMPDIR/Make/Plain/folder.jpg"
    check_cover_art "$TEST_TMPDIR/Make" >/dev/null 2>&1
    assert_equals "keep" "$(cat "$TEST_TMPDIR/Make/Plain/folder.jpg")" "covers make: an existing cover is left alone"
    _teardown
}

test_covers_make_dry_run_writes_nothing() {
    if ! _have_ffmpeg; then assert_equals "1" "1" "covers make: skipped (no ffmpeg)"; return; fi
    _make_setup
    DRY_RUN=true
    local out; out=$(check_cover_art "$TEST_TMPDIR/Make" 2>&1)
    assert_file_not_exists "$TEST_TMPDIR/Make/Plain/folder.jpg" "covers make: dry run creates nothing"
    assert_contains "Would create" "$out" "covers make: dry run says what it would do"
    _teardown
}

test_covers_make_off_by_default_reports_only() {
    if ! _have_ffmpeg; then assert_equals "1" "1" "covers make: skipped (no ffmpeg)"; return; fi
    _make_setup
    COVER_MAKE=false
    check_cover_art "$TEST_TMPDIR/Make" >/dev/null 2>&1
    assert_file_not_exists "$TEST_TMPDIR/Make/Plain/folder.jpg" "covers make: nothing created unless asked"
    _teardown
}

test_covers_make_converts_jpeg_input() {
    if ! _have_ffmpeg; then assert_equals "1" "1" "covers make: skipped (no ffmpeg)"; return; fi
    _make_setup
    mkdir -p "$TEST_TMPDIR/Make/Jpeg"
    ffmpeg -v error -y -f lavfi -i testsrc=duration=1:size=300x200:rate=1 -frames:v 1 "$TEST_TMPDIR/Make/Jpeg/folder.jpeg" </dev/null
    check_cover_art "$TEST_TMPDIR/Make" >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/Make/Jpeg/folder.jpg" "covers make: folder.jpeg converted (no -ss on a still image)"
    _teardown
}

test_covers_make_unreadable_video_uses_its_thumbnail() {
    if ! _have_ffmpeg; then assert_equals "1" "1" "covers make: skipped (no ffmpeg)"; return; fi
    _make_setup
    mkdir -p "$TEST_TMPDIR/Make/Broken"
    head -c 4096 /dev/urandom > "$TEST_TMPDIR/Make/Broken/clip.mp4"
    ffmpeg -v error -y -f lavfi -i testsrc=duration=1:size=320x240:rate=1 -frames:v 1 "$TEST_TMPDIR/Make/Broken/clip.mp4.jpg" </dev/null
    local out; out=$(check_cover_art "$TEST_TMPDIR/Make" 2>&1)
    assert_file_exists "$TEST_TMPDIR/Make/Broken/folder.jpg" "covers make: unreadable video falls back to its thumbnail"
    assert_contains "used its thumbnail clip.mp4.jpg" "$out" "covers make: says where the cover came from"
    _teardown
}

test_covers_make_unreadable_video_without_thumbnail_fails_cleanly() {
    if ! _have_ffmpeg; then assert_equals "1" "1" "covers make: skipped (no ffmpeg)"; return; fi
    _make_setup
    mkdir -p "$TEST_TMPDIR/Make/Broken"
    head -c 4096 /dev/urandom > "$TEST_TMPDIR/Make/Broken/clip.mp4"
    local out; out=$(check_cover_art "$TEST_TMPDIR/Make" 2>&1)
    assert_file_not_exists "$TEST_TMPDIR/Make/Broken/folder.jpg" "covers make: no cover from an unreadable video"
    assert_contains "failed" "$out" "covers make: failure reported"
    assert_equals "0" "$(find "$TEST_TMPDIR/Make/Broken" -name '.vmgr-cover*' | wc -l | tr -d ' ')" "covers make: no temp file left behind"
    _teardown
}

# ── Fetching from ThePornDB (curl is replaced; nothing goes over the network) ──

_fetch_setup() {
    TPDB_CACHE=(); TPDB_CHOSEN=(); TPDB_ASKED=0; TPDB_CHOOSE=false
    TEST_TMPDIR="$(mktemp -d)"
    LOG_DIR="$TEST_TMPDIR/logs"
    COVER_FILENAMES="folder.jpg"; COVER_CASE_INSENSITIVE=true; COVER_LEAF_ONLY=true
    COVER_REQUIRE_VIDEOS=false; COVER_SHOW_PRESENT=false; COVER_REPORT_FILE=""
    COVER_MAKE=true; COVER_FETCH=true; COVER_FETCH_DELAY=0; COVER_BACK_FILENAME="2.jpg"
    DRY_RUN=false; TPDB_TOKEN="test-token"
    mkdir -p "$TEST_TMPDIR/lib/Some Title 10_720p"
    FAKE_CODE=200
    FAKE_TITLES='["Some Title 10","Some Title 2"]'
}
_fetch_teardown() {
    unset -f curl
    COVER_MAKE=false; COVER_FETCH=""; TPDB_TOKEN=""; DRY_RUN=false
    _teardown
}
_curl_fake() {
    local out="" url="" prev="" a
    for a in "$@"; do
        [[ "$prev" == -o ]] && out="$a"
        [[ "$a" == https://* ]] && url="$a"
        prev="$a"
    done
    if [[ "$url" == */movies ]]; then
        cat >/dev/null
        jq -n --argjson t "$FAKE_TITLES" '{data: [$t | to_entries[] | {title: .value, date: "2020-01-01",
            background: {full: "https://cdn.theporndb.net/f\(.key).jpg"},
            background_back: {full: "https://cdn.theporndb.net/b\(.key).jpg"}}]}' > "$out"
    else
        printf '\xff\xd8\xff%s' "${url##*/}" > "$out"
    fi
    printf '%s' "$FAKE_CODE"
}
_run_fetch() { curl() { _curl_fake "$@"; }; log_error() { echo "$*"; }; check_cover_art "$TEST_TMPDIR/lib" 2>&1; }

test_covers_fetch_saves_front_and_back() {
    _fetch_setup
    local d="$TEST_TMPDIR/lib/Some Title 10_720p"
    _run_fetch >/dev/null
    assert_contains "f0.jpg" "$(cat "$d/folder.jpg" 2>/dev/null)" "covers fetch: front saved as folder.jpg"
    assert_contains "b0.jpg" "$(cat "$d/2.jpg" 2>/dev/null)" "covers fetch: back saved as 2.jpg"
    _fetch_teardown
}

test_covers_fetch_never_overwrites_the_back() {
    _fetch_setup
    local d="$TEST_TMPDIR/lib/Some Title 10_720p"
    echo mine > "$d/2.jpg"
    _run_fetch >/dev/null
    assert_equals "mine" "$(cat "$d/2.jpg")" "covers fetch: existing 2.jpg kept"
    _fetch_teardown
}

test_covers_fetch_dry_run_writes_nothing() {
    _fetch_setup
    DRY_RUN=true
    local out; out=$(_run_fetch)
    assert_contains "Would save folder.jpg and 2.jpg" "$out" "covers fetch --dry-run: says what it would save"
    assert_equals "0" "$(find "$TEST_TMPDIR/lib" -type f | wc -l | tr -d ' ')" "covers fetch --dry-run: no files"
    _fetch_teardown
}

test_covers_fetch_skips_an_unclear_match() {
    _fetch_setup
    FAKE_TITLES='["Some Title 10","Some Title #10"]'
    local out; out=$(_run_fetch)
    assert_contains "2 titles match, skipped" "$out" "covers fetch: two matches are not guessed"
    assert_file_not_exists "$TEST_TMPDIR/lib/Some Title 10_720p/folder.jpg" "covers fetch: nothing saved"
    _fetch_teardown
}

test_covers_fetch_refused_token_makes_nothing() {
    _fetch_setup
    FAKE_CODE=401
    local out; out=$(_run_fetch)
    assert_contains "refused the request" "$out" "covers fetch: refused token reported"
    assert_file_not_exists "$TEST_TMPDIR/lib/Some Title 10_720p/folder.jpg" "covers fetch: no fallback cover after an error"
    _fetch_teardown
}


test_covers_fetch_adds_a_missing_back_in_nested_folders() {
    _fetch_setup
    local d="$TEST_TMPDIR/lib/deeper/Some Title 10"
    rmdir "$TEST_TMPDIR/lib/Some Title 10_720p"
    mkdir -p "$d"; echo mine > "$d/folder.jpg"
    _run_fetch >/dev/null
    assert_equals "mine" "$(cat "$d/folder.jpg")" "covers fetch: existing front kept"
    assert_contains "b0.jpg" "$(cat "$d/2.jpg" 2>/dev/null)" "covers fetch: back added beside an existing front"
    _fetch_teardown
}

test_covers_fetch_stops_after_a_rate_limit() {
    _fetch_setup
    mkdir -p "$TEST_TMPDIR/lib/Other"; touch "$TEST_TMPDIR/lib/Other/folder.jpg"
    FAKE_CODE=429
    local out; out=$(_run_fetch)
    assert_equals "1" "$(grep -c 'too many requests' <<< "$out")" "covers fetch: asks once, then stops for the backs too"
    _fetch_teardown
}

test_covers_summary_counts() {
    _setup
    check_cover_art "$TEST_TMPDIR" >/dev/null 2>&1
    assert_equals "3:1:0" "${STATS[covers_checked]}:${STATS[covers_missing]}:${STATS[covers_made]:-0}" "covers: counts reach the summary"
    _teardown
}

test_covers_menu_check_offers_to_create() {
    _setup
    local out
    out="$(HOME="$TEST_TMPDIR" bash -c '
        root="$1"; dir="$2"
        for m in core platform logging utils theme covers ui; do source "$root/lib/$m.sh"; done >/dev/null 2>&1
        get_directory_input() { TARGET_FOLDER="$dir"; }
        ui_pause() { :; }
        _cover_make_one() { echo "MADE ${1##*/}"; }
        ffmpeg() { :; }; ffprobe() { :; }
        COVER_FETCH=false
        _handle_covers_choice 1 <<< y; echo "=== no"; _handle_covers_choice 1 <<< n' _ "$VMGR_ROOT" "$TEST_TMPDIR" 2>&1)"
    assert_contains "MADE Lacks" "${out%%=== no*}" "covers menu: a check offers to create what is missing"
    assert_contains "Covers created" "${out%%=== no*}" "covers menu: the summary says so"
    assert_not_contains "MADE" "${out#*=== no}" "covers menu: answering no creates nothing"
    assert_contains "Covers missing" "${out#*=== no}" "covers menu: and the summary shows what is missing"
    assert_not_contains "Nothing to report" "$out" "covers menu: never \"Nothing to report\""
    _teardown
}

test_picker_starts_on_the_same_number() {
    command -v jq >/dev/null 2>&1 || { assert_equals 1 1 "picker: skipped (no jq)"; return; }
    local start TPDB_PICK_NAME="full/Some Series 16"
    local -a TPDB_PICK=('{"title":"Some Series 9"}' '{"title":"Some Series 19"}' '{"title":"Some Serie 16"}')
    _tpdb_pick_start start; assert_equals "3" "$start" "picker: part 16, not the first in the list"
    TPDB_PICK_NAME="Some Series 7"; _tpdb_pick_start start; assert_equals "S" "$start" "picker: none of these when the part is missing"
    TPDB_PICK_NAME="Some Series 09 (2020)"; _tpdb_pick_start start; assert_equals "1" "$start" "picker: leading zeros and the year do not count"
    TPDB_PICK=('{"title":"Heat 2"}' '{"title":"Heat"}'); TPDB_PICK_NAME="Heat"
    _tpdb_pick_start start; assert_equals "2" "$start" "picker: no number is not part 2"
}
