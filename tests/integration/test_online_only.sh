#!/usr/bin/env bash
# Files that Dropbox or OneDrive keeps online only must not be read: that downloads them.
# A sparse file stands in for one: it has a size, but takes up no space.

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh"
load_vmgr_core
for _m in utils.sh file-ops.sh duplicates.sh covers.sh movies.sh organize.sh catalog.sh; do load_module_under_test "$_m"; done

_strip() { sed 's/\x1b\[[0-9;]*m//g'; }

_setup() {
    TEST_TMPDIR="$(mktemp -d)"
    LIB="$TEST_TMPDIR/lib"; LOG_DIR="$TEST_TMPDIR/logs"; UNDO_LOG_DIR="$LOG_DIR/undo"
    mkdir -p "$LIB/Here" "$LIB/Away" "$UNDO_LOG_DIR"
    head -c 5000 /dev/zero | tr '\0' x > "$LIB/Here/here.mp4"
    truncate -s 5000 "$LIB/Away/away's [1].mp4"
    ONLINE_CHECK=always; INCLUDE_ONLINE_ONLY=false; DRY_RUN=false; VERBOSE=false
    READS="$TEST_TMPDIR/reads"; : > "$READS"
    reset_statistics
}
_teardown() { [[ -n "$TEST_TMPDIR" && -d "$TEST_TMPDIR" ]] && rm -rf "$TEST_TMPDIR"; }

_probe="$(mktemp)"; truncate -s 5000 "$_probe" 2>/dev/null
_blocks="$(stat --printf '%b' "$_probe" 2>/dev/null)"; rm -f "$_probe"
if [[ "$_blocks" != 0 ]]; then
    test_online_only_skipped() { assert_equals "1" "1" "online-only tests skipped (needs GNU stat and sparse files)"; }
    return 0 2>/dev/null || exit 0
fi

test_online_only_is_recognized() {
    _setup
    is_online_only "$LIB/Away/away's [1].mp4"; assert_equals "0" "$?" "online: a file without disk space"
    is_online_only "$LIB/Here/here.mp4"; assert_equals "1" "$?" "online: not an ordinary file"
    truncate -s 500 "$LIB/small.mp4"
    is_online_only "$LIB/small.mp4"; assert_equals "1" "$?" "online: not a tiny file"
    INCLUDE_ONLINE_ONLY=true
    is_online_only "$LIB/Away/away's [1].mp4"; assert_equals "1" "$?" "online: --include-online turns the check off"
    INCLUDE_ONLINE_ONLY=false; ONLINE_CHECK=auto
    OS_TYPE=Linux is_online_only "$LIB/Away/away's [1].mp4"; assert_equals "1" "$?" "online: sparse files elsewhere are ordinary files"
    _teardown
}

test_online_only_list() {
    _setup
    local out; local -a LOCAL_FILES=("$LIB/Here/here.mp4" "$LIB/Away/away's [1].mp4")
    log_warning() { echo "$*" >&2; }
    drop_online_only "$LIB" video 2> "$TEST_TMPDIR/msg"
    out="$(_strip < "$TEST_TMPDIR/msg")"
    assert_equals "$LIB/Here/here.mp4" "${LOCAL_FILES[*]}" "online: only the local file is kept"
    assert_equals "1 5000" "$ONLINE_SKIPPED $ONLINE_SKIPPED_BYTES" "online: how many, and how large"
    assert_contains "Left out 1 online-only video " "$out" "online: says so"
    assert_contains "--include-online" "$out" "online: and how to read it anyway"
    _teardown
}

test_health_does_not_read_online_only() {
    _setup
    ffprobe() { printf '%s\n' "$*" >> "$READS"; printf 'width=1920\nheight=1080\nduration=10\n'; }
    ffmpeg() { printf '%s\n' "$*" >> "$READS"; echo "0, 0, 0, 1, 1, 0x1"; }
    HEALTH_MIN_HEIGHT=720 library_health "$LIB" >/dev/null 2>&1
    unset -f ffprobe ffmpeg
    assert_contains "here.mp4" "$(cat "$READS")" "health: local videos are checked"
    assert_not_contains "away" "$(cat "$READS")" "health: online-only ones are not read"
    _teardown
}

test_duplicates_do_not_read_online_only() {
    _setup
    cp "$LIB/Here/here.mp4" "$LIB/Here/copy.mp4"; truncate -s 5000 "$LIB/Away/b.mp4"
    _dup_find_candidates "$LIB" >/dev/null 2>&1
    assert_equals "2" "${#DUP_CANDIDATES[@]}" "duplicates: only the local copies are compared"
    INCLUDE_ONLINE_ONLY=true; _dup_find_candidates "$LIB" >/dev/null 2>&1
    assert_equals "4" "${#DUP_CANDIDATES[@]}" "duplicates: all of them with --include-online"
    _teardown
}

test_covers_do_not_read_online_only() {
    _setup
    ffmpeg() { echo read >> "$READS"; return 1; }; ffprobe() { echo read >> "$READS"; }
    local out; COVER_ROOT="$LIB" COVER_FILENAMES=folder.jpg
    out="$(_cover_make_one "$LIB/Away" | _strip)"
    unset -f ffprobe ffmpeg
    assert_contains "online-only" "$out" "covers: says why there is none"
    assert_equals "" "$(cat "$READS")" "covers: the video is not read"
    _teardown
}

test_catalog_lists_but_does_not_read_online_only() {
    command -v jq >/dev/null 2>&1 || { assert_equals 1 1 "catalog: skipped (no jq)"; return; }
    _setup
    CATALOG_DB="$TEST_TMPDIR/c.json"; CATALOG_DRIVES_DB="$TEST_TMPDIR/d.json"
    CATALOG_VIDEOS=true; CATALOG_IMAGES=true; CATALOG_AUDIO=true; CATALOG_INCLUDE_METADATA=true; CATALOG_INCLUDE_HASH=true
    ffprobe() { printf '%s\n' "$*" >> "$READS"; }
    calculate_file_hash() { echo "$1" >> "$READS"; echo x; }
    catalog_drive "$LIB" true >/dev/null 2>&1
    unset -f ffprobe; load_module_under_test platform.sh
    assert_equals "2" "$(jq '.videos | length' "$CATALOG_DB")" "catalog: both videos are listed"
    assert_equals "5000" "$(jq '.videos[] | select(.filename | startswith("away")) | .file_size' "$CATALOG_DB")" "catalog: with the size"
    assert_equals "0" "$(jq '[.videos[] | select(.filename | startswith("away")) | .. | strings | select(test("^[0-9a-f]{64}$"))] | length' "$CATALOG_DB")" "catalog: without a hash"
    assert_equals "1" "$(jq '[.videos[] | select(.filename == "here.mp4") | .. | strings | select(test("^[0-9a-f]{64}$"))] | length' "$CATALOG_DB")" "catalog: local videos are hashed"
    assert_not_contains "away" "$(cat "$READS")" "catalog: online-only ones are not read"
    _teardown
}
