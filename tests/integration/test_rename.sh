#!/usr/bin/env bash
# Integration tests for rename operations in lib/file-ops.sh:
#   rename_files_in_directory, remove_dashes_in_directory, fix_bracket_spacing_in_directory

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh"
load_vmgr_core
load_module_under_test "utils.sh"
load_module_under_test "file-ops.sh"

# Every test gets a fresh temp directory.
_setup() {
    TEST_TMPDIR="$(mktemp -d)"
}
_teardown() {
    [[ -n "$TEST_TMPDIR" && -d "$TEST_TMPDIR" ]] && rm -rf "$TEST_TMPDIR"
}

# ── rename_files_in_directory ─────────────────────────────────────────────────

test_rename_applies_bracket_notation() {
    _setup
    touch "$TEST_TMPDIR/studio filename.mp4"
    rename_files_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/[Studio] filename.mp4" \
        "rename: bracket notation applied"
    _teardown
}

test_rename_brings_subtitles_along() {
    _setup
    local d="$TEST_TMPDIR" out UNDO_LOG_DIR="$TEST_TMPDIR/undo" UNDO_CURRENT_LOG="" ENABLE_UNDO=true
    mkdir "$UNDO_LOG_DIR"
    touch "$d/studio one.mp4" "$d/studio one.srt" "$d/studio one.en.srt" "$d/studio one_EN.vtt" \
          "$d/studio one.extra.mp4" "$d/studio one.extra.srt" "$d/studio one.extra.en.srt" "$d/studio one more.srt" "$d/studio one.txt"
    out=$(rename_files_in_directory "$d" true 2>&1)
    assert_contains "+ [Studio] one.srt" "$out" "subtitles: preview lists them"
    assert_file_exists "$d/studio one.srt" "subtitles: preview renames nothing"
    rename_files_in_directory "$d" false >/dev/null 2>&1
    assert_file_exists "$d/[Studio] one.srt" "subtitles: same name follows"
    assert_file_exists "$d/[Studio] one.en.srt" "subtitles: language tag kept"
    assert_file_exists "$d/[Studio] one_EN.vtt" "subtitles: _EN kept"
    assert_file_exists "$d/[Studio] one.extra.srt" "subtitles: another video's stay with it"
    assert_file_exists "$d/[Studio] one.extra.en.srt" "subtitles: also with a language tag"
    assert_file_exists "$d/studio one more.srt" "subtitles: a longer name is left alone"
    assert_file_exists "$d/studio one.txt" "subtitles: other files are left alone"
    out=$(cat "$UNDO_LOG_DIR"/*.log 2>/dev/null)
    assert_contains "[Studio] one_EN.vtt" "$out" "subtitles: recorded for undo"
    _teardown
}

test_rename_subtitles_stay_with_the_longer_name() {
    _setup
    local d="$TEST_TMPDIR" _SUBTITLE_NAMES=("a.extra.en.srt" "a.srt")
    touch "$d/b.mp4" "$d/a.extra.mp4" "$d/a.extra.en.srt" "$d/a.srt"
    _rename_subtitles_of "$d" "a.mp4" "b.mp4" >/dev/null 2>&1
    assert_file_exists "$d/a.extra.en.srt" "subtitles: left for the video with the longer name"
    assert_file_exists "$d/b.srt" "subtitles: the short name's own follow"
    _teardown
}

test_rename_never_overwrites_subtitles() {
    _setup
    touch "$TEST_TMPDIR/studio one.mp4"
    echo mine > "$TEST_TMPDIR/[Studio] one.srt"
    echo other > "$TEST_TMPDIR/studio one.srt"
    rename_files_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1
    assert_equals "mine" "$(cat "$TEST_TMPDIR/[Studio] one.srt")" "subtitles: existing file not overwritten"
    assert_file_exists "$TEST_TMPDIR/studio one.srt" "subtitles: the other one stays put"
    _teardown
}

test_rename_removes_dashes_in_full_cleanup() {
    _setup
    touch "$TEST_TMPDIR/studio - filename.mp4"
    rename_files_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1
    # cleanup_filename: remove_dashes → apply_bracket → fix_spacing
    # "studio - filename.mp4" → "studio filename.mp4" → "[Studio] filename.mp4"
    assert_file_exists "$TEST_TMPDIR/[Studio] filename.mp4" \
        "rename: dash removed and bracket applied"
    _teardown
}

test_rename_dry_run_leaves_file_unchanged() {
    _setup
    touch "$TEST_TMPDIR/studio filename.mp4"
    rename_files_in_directory "$TEST_TMPDIR" true >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/studio filename.mp4" \
        "rename dry-run: original file unchanged"
    assert_file_not_exists "$TEST_TMPDIR/[Studio] filename.mp4" \
        "rename dry-run: new file not created"
    _teardown
}

test_rename_ignores_non_video_files() {
    _setup
    touch "$TEST_TMPDIR/document.txt"
    rename_files_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/document.txt" \
        "rename: .txt file untouched"
    _teardown
}

test_rename_empty_directory_exits_cleanly() {
    _setup
    local rc=0
    rename_files_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1 || rc=$?
    assert_equals "0" "$rc" "rename: empty dir exits 0"
    _teardown
}

test_rename_already_correct_skipped() {
    _setup
    touch "$TEST_TMPDIR/[Studio] name.mp4"
    rename_files_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/[Studio] name.mp4" \
        "rename: already-correct file untouched"
    _teardown
}

test_rename_multiple_files() {
    _setup
    touch "$TEST_TMPDIR/alpha file.mp4"
    touch "$TEST_TMPDIR/beta file.mkv"
    rename_files_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/[Alpha] file.mp4" "rename: first of multiple files renamed"
    assert_file_exists "$TEST_TMPDIR/[Beta] file.mkv"  "rename: second of multiple files renamed"
    _teardown
}

# ── remove_dashes_in_directory ────────────────────────────────────────────────

test_remove_dashes_dir() {
    _setup
    touch "$TEST_TMPDIR/file - name.mp4"
    remove_dashes_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/file name.mp4" \
        "remove_dashes_dir: dash removed"
    _teardown
}

test_remove_dashes_dir_dry_run() {
    _setup
    touch "$TEST_TMPDIR/file - name.mp4"
    remove_dashes_in_directory "$TEST_TMPDIR" true >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/file - name.mp4" \
        "remove_dashes_dir dry-run: original unchanged"
    _teardown
}

test_remove_dashes_dir_no_dash_unchanged() {
    _setup
    touch "$TEST_TMPDIR/nodash.mp4"
    remove_dashes_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/nodash.mp4" \
        "remove_dashes_dir: no-dash file unchanged"
    _teardown
}

# ── fix_bracket_spacing_in_directory ─────────────────────────────────────────

test_fix_spacing_dir() {
    _setup
    touch "$TEST_TMPDIR/[Studio]name.mp4"
    fix_bracket_spacing_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/[Studio] name.mp4" \
        "fix_spacing_dir: space added after bracket"
    _teardown
}

test_fix_spacing_dir_dry_run() {
    _setup
    touch "$TEST_TMPDIR/[Studio]name.mp4"
    fix_bracket_spacing_in_directory "$TEST_TMPDIR" true >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/[Studio]name.mp4" \
        "fix_spacing_dir dry-run: original unchanged"
    _teardown
}

test_fix_spacing_dir_already_correct() {
    _setup
    touch "$TEST_TMPDIR/[Studio] name.mp4"
    fix_bracket_spacing_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/[Studio] name.mp4" \
        "fix_spacing_dir: correct file unchanged"
    _teardown
}

# ── --pattern ────────────────────────────────────────────────────────────────

test_rename_uses_selected_pattern() {
    _setup
    touch "$TEST_TMPDIR/Show.Name.1080p.x264.mp4"
    RENAME_PATTERN=strip-junk rename_files_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/Show Name.mp4" "rename --pattern strip-junk: renamed"
    _teardown
}

test_rename_rejects_unknown_pattern() {
    _setup
    touch "$TEST_TMPDIR/studio name.mp4"
    RENAME_PATTERN=bogus rename_files_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1
    assert_not_equals "0" "$?" "rename: unknown pattern fails"
    assert_file_exists "$TEST_TMPDIR/studio name.mp4" "rename: unknown pattern leaves files alone"
    _teardown
}

test_rename_tidy_option() {
    _setup
    touch "$TEST_TMPDIR/[Adultauditions] 25.02.21.yuri.my.pre.audition.480p.mp4"
    TIDY_NAMES=true rename_files_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/[AdultAuditions] 25.02.21 Yuri My Pre Audition.mp4" "rename --tidy: studio, dotted name and junk"
    _teardown
}

test_rename_dates_option_normalizes_dates() {
    _setup
    touch "$TEST_TMPDIR/Show 2024-03-05 final.mp4"
    NORMALIZE_DATES=true RENAME_PATTERN=title-case rename_files_in_directory "$TEST_TMPDIR" false >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/Show 05.03.2024 Final.mp4" "rename --dates: date rewritten after the pattern"
    _teardown
}
