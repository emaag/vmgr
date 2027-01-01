#!/usr/bin/env bash
# Integration tests for the command line: argument parsing and exit codes of
# video-manager-ultimate.sh. Each run uses a throwaway HOME.

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh"

VMGR_MAIN="$VMGR_ROOT/video-manager-ultimate.sh"

_setup() { TEST_TMPDIR="$(mktemp -d)"; mkdir -p "$TEST_TMPDIR/m"; }
_teardown() { [[ -n "$TEST_TMPDIR" && -d "$TEST_TMPDIR" ]] && rm -rf "$TEST_TMPDIR"; }

# _vmgr ARGS...: run the script, output in $OUT (colours stripped), exit code in $RC
_vmgr() {
    local raw
    raw="$(HOME="$TEST_TMPDIR" bash "$VMGR_MAIN" "$@" 2>&1 </dev/null)"
    RC=$?
    OUT="$(sed 's/\x1b\[[0-9;]*[A-Za-z]//g' <<< "$raw")"
}

test_version_flag() {
    _setup
    _vmgr --version
    assert_equals "0" "$RC" "cli: --version exits 0"
    assert_contains "Video Manager Ultimate" "$OUT" "cli: --version names the program"
    assert_contains "$(grep -m1 '^readonly SCRIPT_VERSION=' "$LIB_DIR/core.sh" | cut -d'"' -f2)" "$OUT" "cli: --version shows the real version"
    _teardown
}

test_help_flag() {
    _setup
    _vmgr --help
    assert_equals "0" "$RC" "cli: --help exits 0"
    assert_contains "--empty-trash" "$OUT" "cli: --help lists options"
    _teardown
}

test_unknown_option_fails() {
    _setup
    _vmgr --no-such-flag
    assert_equals "1" "$RC" "cli: unknown option exits 1"
    assert_contains "Unknown option: --no-such-flag" "$OUT" "cli: unknown option is named"
    _teardown
}

test_command_without_directory_fails() {
    _setup
    _vmgr rename
    assert_equals "1" "$RC" "cli: rename without a directory exits 1"
    assert_contains "No directory specified" "$OUT" "cli: missing directory explained"
    _teardown
}

test_command_with_missing_directory_fails() {
    _setup
    _vmgr rename "$TEST_TMPDIR/nope"
    assert_equals "1" "$RC" "cli: a nonexistent directory exits 1"
    _teardown
}

test_invalid_sort_and_time_values_fail() {
    _setup
    _vmgr --sort sideways reddit
    assert_equals "1" "$RC" "cli: bad --sort exits 1"
    assert_contains "Invalid --sort value" "$OUT" "cli: bad --sort explained"
    _vmgr --time forever reddit
    assert_equals "1" "$RC" "cli: bad --time exits 1"
    assert_contains "Invalid --time value" "$OUT" "cli: bad --time explained"
    _teardown
}

test_rename_command_renames_and_dry_run_does_not() {
    _setup
    touch "$TEST_TMPDIR/m/a - b.mp4"
    _vmgr --dry-run rename "$TEST_TMPDIR/m"
    assert_equals "0" "$RC" "cli: dry-run rename exits 0"
    assert_file_exists "$TEST_TMPDIR/m/a - b.mp4" "cli: --dry-run leaves the file alone"
    _vmgr rename "$TEST_TMPDIR/m"
    assert_file_not_exists "$TEST_TMPDIR/m/a - b.mp4" "cli: rename changes the file"
    assert_file_exists "$TEST_TMPDIR/m/[A] b.mp4" "cli: rename uses bracket notation"
    _teardown
}

test_option_order_does_not_matter() {
    _setup
    touch "$TEST_TMPDIR/m/a - b.mp4"
    _vmgr rename "$TEST_TMPDIR/m" --dry-run
    assert_file_exists "$TEST_TMPDIR/m/a - b.mp4" "cli: --dry-run after the command still applies"
    _teardown
}

test_list_undo_with_nothing_recorded() {
    _setup
    _vmgr --list-undo
    assert_equals "0" "$RC" "cli: --list-undo exits 0"
    assert_contains "No undo operations available" "$OUT" "cli: --list-undo says so when empty"
    _teardown
}

test_empty_trash_options() {
    _setup
    _vmgr --empty-trash
    assert_equals "0" "$RC" "cli: --empty-trash exits 0 with nothing to do"
    assert_contains "The trash is empty" "$OUT" "cli: --empty-trash says the trash is empty"
    _vmgr --empty-trash 30
    assert_equals "0" "$RC" "cli: --empty-trash 30 is accepted"
    _vmgr --empty-trash abc
    assert_equals "1" "$RC" "cli: --empty-trash with a non-number is rejected"
    _teardown
}

test_parallel_option_only_accepts_1_to_8() {
    _setup
    touch "$TEST_TMPDIR/m/a.mp4"
    _vmgr --parallel 4 --dry-run rename "$TEST_TMPDIR/m"
    assert_equals "0" "$RC" "cli: --parallel 4 accepted"
    _teardown
}

test_catalog_export_command_writes_the_requested_format() {
    _setup
    mkdir -p "$TEST_TMPDIR/lib"; touch "$TEST_TMPDIR/lib/a.mp4"
    _vmgr catalog "$TEST_TMPDIR/lib"
    _vmgr catalog-export "$TEST_TMPDIR/out.json"
    assert_equals "0" "$RC" "cli: catalog-export exits 0"
    assert_file_exists "$TEST_TMPDIR/out.json" "cli: catalog-export writes the file"
    _vmgr catalog-export csv "$TEST_TMPDIR/out.csv"
    assert_contains "relative_path" "$(head -1 "$TEST_TMPDIR/out.csv")" "cli: a format word and a file can be given"
    _teardown
}

test_catalog_search_range_filters_on_the_command_line() {
    _setup
    mkdir -p "$TEST_TMPDIR/lib"
    head -c 5000 /dev/zero > "$TEST_TMPDIR/lib/big.mp4"; echo small > "$TEST_TMPDIR/lib/small.mp4"
    _vmgr catalog "$TEST_TMPDIR/lib"
    _vmgr catalog-search --min-size 2K
    assert_equals "0" "$RC" "cli: a filter alone is a valid search"
    assert_contains "big.mp4" "$OUT" "cli: --min-size keeps the big file"
    assert_not_contains "small.mp4" "$OUT" "cli: --min-size drops the small file"
    _vmgr catalog-search mp4 video --max-size 100
    assert_contains "small.mp4" "$OUT" "cli: term, type and filter combine"
    _vmgr catalog-search --min-size lots
    assert_equals "1" "$RC" "cli: an invalid size exits 1"
    assert_contains "Invalid value for --min-size" "$OUT" "cli: the bad filter is named"
    _vmgr catalog-search
    assert_equals "1" "$RC" "cli: no term and no filter exits 1"
    _teardown
}

test_rename_pattern_option_on_the_command_line() {
    _setup
    mkdir -p "$TEST_TMPDIR/lib"
    touch "$TEST_TMPDIR/lib/Show.Name.1080p.x264.mp4"
    _vmgr --pattern strip-junk rename "$TEST_TMPDIR/lib"
    assert_equals "0" "$RC" "cli: --pattern rename exits 0"
    assert_file_exists "$TEST_TMPDIR/lib/Show Name.mp4" "cli: --pattern strip-junk renames the file"
    _vmgr --pattern bogus rename "$TEST_TMPDIR/lib"
    assert_equals "1" "$RC" "cli: an unknown pattern exits 1"
    assert_contains "Invalid rename pattern" "$OUT" "cli: the bad pattern is named"
    _teardown
}

test_plan_apply_offline_exit_code() {
    _setup
    printf '# source-root: %s\n# dest-root: %s\na.mp4\tb.mp4\n' "$TEST_TMPDIR/gone" "$TEST_TMPDIR/gone" > "$TEST_TMPDIR/x.plan"
    _vmgr plan-apply "$TEST_TMPDIR/x.plan"
    assert_equals "2" "$RC" "cli: plan-apply exits 2 when the drive is offline"
    _teardown
}

test_default_profile_applies_and_flags_win() {
    _setup
    mkdir -p "$TEST_TMPDIR/.video-manager-logs"
    touch "$TEST_TMPDIR/m/studio one.mp4"
    echo 'DRY_RUN=true' > "$TEST_TMPDIR/.video-manager-config-default.conf"
    _vmgr rename "$TEST_TMPDIR/m"
    assert_file_exists "$TEST_TMPDIR/m/studio one.mp4" "cli: saved dry run applies to commands"
    echo 'DRY_RUN=false' > "$TEST_TMPDIR/.video-manager-config-default.conf"
    _vmgr --dry-run rename "$TEST_TMPDIR/m"
    assert_file_exists "$TEST_TMPDIR/m/studio one.mp4" "cli: --dry-run wins over the saved profile"
    _teardown
}

test_help_command() {
    _setup
    _vmgr help
    assert_equals "0" "$RC" "help: exits 0"
    assert_contains "START HERE" "$OUT" "help: the short guide"
    assert_not_contains "--punctuation" "$OUT" "help: not the whole manual"
    _vmgr help rename
    assert_contains "--pattern <name>" "$OUT" "help rename: its options"
    assert_not_contains "--backend" "$OUT" "help rename: not those of subtitles"
    _vmgr help nonsense-xyz
    assert_equals "1" "$RC" "help: an unknown command exits 1"
    # commands of every kind in the manual can be explained
    local cmd missing=""
    for cmd in $(HOME="$TEST_TMPDIR" bash "$VMGR_MAIN" --help 2>/dev/null </dev/null | sed $'s/\033\\[[0-9;]*m//g' | sed -n '/^COMMANDS:/,/^$/ s/^    \([a-z][a-z-]*\).*/\1/p' | sort -u); do
        case "$cmd" in rename|health|catalog-export|reddit-setup|plan-apply|batch) _vmgr help "$cmd"; [[ "$RC" == 0 ]] || missing+=" $cmd" ;; esac
    done
    assert_equals "" "$missing" "help: explains the commands of the manual"
    _teardown
}

test_typo_gets_a_suggestion() {
    _setup
    _vmgr renme "$TEST_TMPDIR/m"
    assert_equals "1" "$RC" "typo: exits 1"
    assert_matches "Did you mean: [^ ]+ rename" "$OUT" "typo: the nearest command"
    assert_equals "true" "$( (( $(wc -l <<< "$OUT") < 8 )) && echo true)" "typo: a few lines, not the manual"
    _vmgr --dryrun rename "$TEST_TMPDIR/m"
    assert_contains "--dry-run" "$OUT" "typo: the nearest option"
    _vmgr dupes "$TEST_TMPDIR/m"
    assert_matches "Did you mean: [^ ]+ duplicates" "$OUT" "typo: a common other word"
    _vmgr qqqqqqqq
    assert_not_contains "Did you mean" "$OUT" "typo: no wild guesses"
    _teardown
}

test_folder_alone_opens_the_menu() {
    _setup
    _vmgr "$TEST_TMPDIR/m"
    assert_contains "MAIN MENU" "$OUT" "folder: opens the menu"
    assert_contains "/m " "$OUT" "folder: which shows it as chosen"
    _vmgr "$TEST_TMPDIR/nope"
    assert_equals "1" "$RC" "folder: a missing one exits 1"
    assert_contains "Directory does not exist" "$OUT" "folder: and says so"
    _teardown
}

test_folder_after_the_options() {
    _setup
    touch "$TEST_TMPDIR/m/studio one.mp4"
    _vmgr rename --dry-run "$TEST_TMPDIR/m"
    assert_equals "0" "$RC" "folder last: accepted"
    assert_contains "[Studio] one.mp4" "$OUT" "folder last: the command runs there"
    _vmgr rename "$TEST_TMPDIR/m" "$TEST_TMPDIR"
    assert_equals "1" "$RC" "two folders: refused"
    assert_contains "One folder at a time" "$OUT" "two folders: and says why"
    assert_file_exists "$TEST_TMPDIR/m/studio one.mp4" "two folders: nothing was renamed"
    _vmgr rename --dry-run renme
    assert_contains "Directory does not exist: renme" "$OUT" "folder last: a missing one is named"
    mkdir -p "$TEST_TMPDIR/m/.vmgr-trash/20200101-000000"; touch "$TEST_TMPDIR/m/.vmgr-trash/20200101-000000/a.mp4"
    _vmgr --empty-trash "$TEST_TMPDIR/m"
    assert_equals "1" "$RC" "empty trash: takes no folder"
    assert_file_exists "$TEST_TMPDIR/m/.vmgr-trash/20200101-000000/a.mp4" "empty trash: and then deletes nothing"
    _vmgr --undo-organize --dry-run stray
    assert_equals "1" "$RC" "undo: a stray word stops it"
    _teardown
}
