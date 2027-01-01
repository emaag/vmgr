#!/usr/bin/env bash
# Integration tests for lib/health.sh: going through what the library health check found

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh"
load_vmgr_core
for _m in utils.sh covers.sh theme.sh movies.sh health.sh duplicates.sh organize.sh; do load_module_under_test "$_m"; done
stub_logging

if ! command -v ffmpeg >/dev/null 2>&1; then
    test_health_fix_skipped() { assert_equals "1" "1" "health fix tests skipped (needs ffmpeg)"; }
    return 0 2>/dev/null || exit 0
fi

# made once; the runner cleans up its throwaway home
_VIDEOS="$(mktemp -d "${TEST_HOME:-${TMPDIR:-/tmp}}/videos.XXXXXX")"
ffmpeg -v error -f lavfi -i "testsrc=size=1280x720:rate=5:duration=60" -g 5 -c:v libx264 -preset ultrafast -movflags +faststart "$_VIDEOS/good.mp4" </dev/null 2>/dev/null
ffmpeg -v error -f lavfi -i "testsrc=size=320x240:rate=5:duration=2" -c:v libx264 "$_VIDEOS/small.mp4" </dev/null 2>/dev/null
if [[ ! -s "$_VIDEOS/good.mp4" || ! -s "$_VIDEOS/small.mp4" ]]; then
    test_health_fix_skipped() { assert_equals "1" "1" "health fix tests skipped (ffmpeg cannot make videos)"; }
    return 0 2>/dev/null || exit 0
fi

BAD="It's [1]/bro ken \$x.mp4"
_setup() {
    TEST_TMPDIR="$(cd "$(mktemp -d)" && pwd -P)"
    LIB="$TEST_TMPDIR/lib"; LOG_DIR="$TEST_TMPDIR/logs"; UNDO_LOG_DIR="$TEST_TMPDIR/undo"; UNDO_CURRENT_LOG=""
    mkdir -p "$LIB/It's [1]" "$LIB/Good" "$LIB/Small" "$UNDO_LOG_DIR" "$TEST_TMPDIR/aside"
    cp "$_VIDEOS/good.mp4" "$LIB/Good/a.mp4"; cp "$_VIDEOS/good.mp4" "$LIB/Good/b.mp4"
    cp "$_VIDEOS/small.mp4" "$LIB/Small/small.mp4"
    echo junk > "$LIB/$BAD"
    head -c "$(( $(wc -c < "$_VIDEOS/good.mp4") / 2 ))" "$_VIDEOS/good.mp4" > "$LIB/Good/cut.mp4"
    DRY_RUN=false; ENABLE_UNDO=true; INTERACTIVE=true; HEALTH_LAST=""; HEALTH_NOTE=""; HEALTH_MIN_HEIGHT=720
    ONLINE_CHECK=auto; ANSWER=0; ASKED=""; TYPED=""; OPENED=""
    ui_confirm() { ASKED="$1"; return "$ANSWER"; }
    ui_pause() { :; }
    ui_ask() { printf -v "$1" '%s' "$TYPED"; }
    open_on_desktop() { OPENED="$1 ${2:-}"; }
    show_header() { :; }
    reset_statistics
}
_teardown() { INTERACTIVE=false; stub_logging; teardown_tmpdir; }
_check() { library_health "$LIB" >/dev/null 2>&1; _health_load; }
# Put the first video of kind $1 on screen
_open() { HEALTH_KIND="$1"; HEALTH_I=0; _health_list; _health_look >/dev/null; }
_kinds() { printf '%s\n' "${HEALTH_ITEMS[@]}" | cut -d$'\x1f' -f1 | sort | tr '\n' ' '; }

test_findings_are_kept() {
    _setup
    _check
    assert_equals "bad dup low short " "$(_kinds)" "findings: one of each kind"
    _open bad; assert_equals "$BAD" "$HEALTH_REL" "findings: a name with quotes, brackets and a dollar"
    assert_equals "unreadable" "$HEALTH_NOW_STATE" "findings: checked again when it is opened"
    _open short; assert_equals "Good/cut.mp4 short" "$HEALTH_REL $HEALTH_NOW_STATE" "findings: the cut-short video"
    _open low; assert_equals "Small/small.mp4 320x240" "$HEALTH_REL $HEALTH_INFO" "findings: low resolution"
    _open dup; assert_equals "Good/b.mp4 = Good/a.mp4" "$HEALTH_REL = $HEALTH_INFO" "findings: the two copies"
    mv "$LIB/Good/a.mp4" "$TEST_TMPDIR/aside/"; cp "$_VIDEOS/good.mp4" "$LIB/$BAD"
    _health_load
    assert_equals "low short 2" "$(_kinds)$HEALTH_GONE" "findings: a changed video and a lost copy are left out"
    mv "$LIB" "$LIB.away"; _health_load; assert_equals "2" "$?" "findings: says when the folder is away"
    HEALTH_LAST="$TEST_TMPDIR/none"; _health_load; assert_equals "1" "$?" "findings: none before the first check"
    _teardown
}

test_a_later_check_replaces_the_findings() {
    _setup
    _check
    mkdir "$TEST_TMPDIR/empty"; library_health "$TEST_TMPDIR/empty" >/dev/null 2>&1
    assert_equals "0" "${#HEALTH_ITEMS[@]}" "findings: nothing is offered after a check without videos"
    LIB="$LIB/Small"; _check
    assert_equals "low " "$(_kinds)" "findings: only those of the last check"
    _teardown
}

test_trash_and_undo() {
    _setup
    _check; _open bad
    ANSWER=1; _handle_health_video t
    assert_file_exists "$LIB/$BAD" "trash: no means no"
    ANSWER=0; _handle_health_video t
    assert_equals "1" "$?" "trash: back to the list after the last one"
    assert_file_not_exists "$LIB/$BAD" "trash: the video is gone from its place"
    assert_equals "1" "$(find "$LIB/.vmgr-trash" -name 'bro ken $x.mp4' | wc -l | tr -d ' ')" "trash: and in the trash"
    assert_equals "dup low short " "$(_kinds)" "trash: it leaves the list"
    INTERACTIVE=false undo_last_operation >/dev/null 2>&1
    assert_equals "junk" "$(cat "$LIB/$BAD" 2>/dev/null)" "trash: undo puts it back"
    _health_load; assert_equals "bad dup low short " "$(_kinds)" "trash: and back on the list"
    _teardown
}

test_dry_run_and_changed_files() {
    _setup
    _check; _open bad
    DRY_RUN=true; _handle_health_video t
    assert_file_exists "$LIB/$BAD" "trash: a dry run moves nothing"
    cp "$_VIDEOS/good.mp4" "$TEST_TMPDIR/new.mp4"; TYPED="$TEST_TMPDIR/new.mp4"; _handle_health_video r >/dev/null
    assert_equals "junk" "$(cat "$LIB/$BAD")" "replace: a dry run changes nothing"
    assert_file_exists "$TEST_TMPDIR/new.mp4" "replace: and leaves the new file"
    DRY_RUN=false; echo "a new download" > "$LIB/$BAD"; _handle_health_video t
    assert_equals "a new download" "$(cat "$LIB/$BAD")" "trash: a file that changed meanwhile is left alone"
    _teardown
}

test_copies_are_compared_first() {
    _setup
    _check; _open dup
    _handle_health_video t; assert_equals "2" "$?" "copies: T is not a choice here"
    # same size, start and end, another middle: not a copy after all
    cp -p "$LIB/Good/a.mp4" "$TEST_TMPDIR/a"
    printf 'XX' | dd of="$LIB/Good/a.mp4" bs=1 seek=$(( $(wc -c < "$TEST_TMPDIR/a") / 2 )) conv=notrunc 2>/dev/null
    _handle_health_video 1
    assert_file_exists "$LIB/Good/b.mp4" "copies: not trashed when the contents differ"
    cp -p "$TEST_TMPDIR/a" "$LIB/Good/a.mp4"
    cp -p "$LIB/Good/a.mp4" "$LIB/Good/c.mp4"; _check; _open dup
    assert_equals "2" "${#HEALTH_LIST[@]}" "copies: three of them are two findings"
    _handle_health_video 2
    assert_file_not_exists "$LIB/Good/a.mp4" "copies: 2 trashes the second one"
    assert_equals "Good/c.mp4 = Good/b.mp4" "$HEALTH_REL = $HEALTH_INFO" "copies: the third is now compared with the one that is left"
    _handle_health_video 1
    assert_file_exists "$LIB/Good/b.mp4" "copies: the last one always stays"
    assert_file_not_exists "$LIB/Good/c.mp4" "copies: 1 trashes the first one"
    if ln "$LIB/Good/b.mp4" "$LIB/Good/link.mp4" 2>/dev/null; then
        _check; _open dup; _handle_health_video 1
        assert_equals "2" "$(find "$LIB/Good" -name 'b.mp4' -o -name 'link.mp4' | wc -l | tr -d ' ')" "copies: two names of one file are left alone"
    fi
    _teardown
}

test_unfinished_downloads() {
    _setup
    # reserved in full, nothing there yet; twice, so they look like copies of each other
    dd if=/dev/zero of="$LIB/Small/new.mp4" bs=1024 count=3000 2>/dev/null
    cp "$LIB/Small/new.mp4" "$LIB/Small/new2.mp4"
    # most of it is there, but the end is still blank
    { head -c 400000 /dev/urandom; head -c 200000 /dev/zero; } > "$LIB/Small/most.mp4"
    _check
    assert_equals "bad dup low part part part short " "$(_kinds)" "unfinished: a kind of its own, neither broken nor copies"
    _open part
    assert_equals "Small/most.mp4" "$HEALTH_REL" "unfinished: also when only the end is missing"
    assert_contains "Let the download finish" "$(show_health_video)" "unfinished: says to wait"
    _health_blank "$LIB/Good/a.mp4"; assert_equals "1" "$?" "unfinished: not a finished video"
    _health_blank "$LIB/$BAD"; assert_equals "1" "$?" "unfinished: not a small broken file"
    _teardown
}

test_third_copy_stays_on_the_list() {
    _setup
    cp -p "$LIB/Good/a.mp4" "$LIB/Good/c.mp4"; _check; _open dup
    _handle_health_video 2
    _health_load; _open dup
    assert_equals "1|Good/c.mp4 = Good/b.mp4" "${#HEALTH_LIST[@]}|$HEALTH_REL = $HEALTH_INFO" "copies: the pair that is left is still listed after coming back"
    INTERACTIVE=false undo_last_operation >/dev/null 2>&1
    _health_load; _open dup
    assert_equals "2" "${#HEALTH_LIST[@]}" "copies: undo puts the trashed one back on the list"
    _teardown
}

test_replace_stopped_just_after_the_move() {
    _setup
    _check; _open bad
    local said="" new="$TEST_TMPDIR/n.mp4" where
    log_error() { said="$*"; }
    cp "$_VIDEOS/good.mp4" "$new"
    mv() { command mv "$@"; [[ "$2" != "$new" ]]; }          # moved, then interrupted
    _health_replace "$new" >/dev/null
    assert_file_exists "$new" "replace stopped: the new file goes back"
    assert_contains "nothing has changed" "$said" "replace stopped: and that is what it says"
    mv() { [[ "$3" == "$new" ]] && return 1; command mv "$@"; [[ "$2" != "$new" ]]; }   # and it cannot go back
    _health_replace "$new" >/dev/null
    unset -f mv
    where="$(find "$LIB" -name '.vmgr-new*')"
    assert_contains "now here: ${where:-nowhere}" "$said" "replace stopped: otherwise it says where the file is"
    assert_equals "junk" "$(cat "$LIB/$BAD")" "replace stopped: the old file is untouched"
    _teardown
}

test_note_shows_on_the_menu() {
    _setup
    _check; _open bad
    _handle_health_video t
    assert_contains "Moved to the trash" "$(show_health_menu)" "note: shown on the menu after the last video of a kind"
    _handle_health_choice 9
    assert_equals "" "$HEALTH_NOTE" "note: gone after the next choice"
    _teardown
}

test_replace_and_undo() {
    _setup
    _check; _open bad
    local final="$LIB/${BAD%.mp4}.mkv" same=no
    mkdir "$TEST_TMPDIR/dl"; cp "$_VIDEOS/good.mp4" "$TEST_TMPDIR/dl/new one.mkv"
    TYPED="  '$TEST_TMPDIR/dl/new one.mkv' "
    ANSWER=1; _handle_health_video r >/dev/null
    assert_equals "junk" "$(cat "$LIB/$BAD")" "replace: no means no"
    ANSWER=0; _handle_health_video r >/dev/null
    cmp -s "$_VIDEOS/good.mp4" "$final" && same=yes
    assert_equals "yes" "$same" "replace: the new file has the old name and its own extension"
    assert_file_not_exists "$LIB/$BAD" "replace: the old one is gone from its place"
    assert_file_not_exists "$TEST_TMPDIR/dl/new one.mkv" "replace: the new file was moved, not copied"
    assert_equals "" "$(find "$LIB" -name '.vmgr-new*')" "replace: nothing left behind"
    INTERACTIVE=false undo_last_operation >/dev/null 2>&1
    assert_equals "junk" "$(cat "$LIB/$BAD" 2>/dev/null)" "replace: one undo brings the old file back"
    assert_file_exists "$TEST_TMPDIR/dl/new one.mkv" "replace: and the new one to where it was"
    _teardown
}

test_replace_refuses() {
    _setup
    _check; _open bad
    local said=""
    log_error() { said="$*"; }; log_warning() { said="$*"; }
    _health_replace "$TEST_TMPDIR/nothing.mp4"; assert_contains "no such file" "$said" "replace: a file that is not there"
    echo x > "$TEST_TMPDIR/x.txt"; _health_replace "$TEST_TMPDIR/x.txt"; assert_contains "not a video" "$said" "replace: not a video"
    _health_replace "$LIB/$BAD"; assert_contains "same file" "$said" "replace: with itself"
    cp "$_VIDEOS/good.mp4" "$TEST_TMPDIR/n.mkv"; echo taken > "$LIB/${BAD%.mp4}.mkv"
    _health_replace "$TEST_TMPDIR/n.mkv"; assert_contains "taken" "$said" "replace: never over another file"
    assert_equals "taken" "$(cat "$LIB/${BAD%.mp4}.mkv")" "replace: which is left alone"
    echo junk2 > "$TEST_TMPDIR/bad.mp4"; ANSWER=1; _health_replace "$TEST_TMPDIR/bad.mp4" >/dev/null
    assert_contains "damaged too" "$said" "replace: warns when the new file is damaged"
    _open low; cp "$_VIDEOS/small.mp4" "$TEST_TMPDIR/s.mp4"; _health_replace "$TEST_TMPDIR/s.mp4" >/dev/null
    assert_contains "no higher resolution" "$said" "replace: warns when it is no better"
    # the new file cannot be moved: nothing may change
    _open bad; ANSWER=0; cp "$_VIDEOS/good.mp4" "$TEST_TMPDIR/n.webm"
    mv() { [[ "$*" == *".vmgr-new"* ]] && return 1; command mv "$@"; }
    _health_replace "$TEST_TMPDIR/n.webm" >/dev/null
    unset -f mv
    assert_contains "nothing has changed" "$said" "replace: says so when the move fails"
    assert_equals "junk" "$(cat "$LIB/$BAD")" "replace: the old file is then still there"
    assert_file_exists "$TEST_TMPDIR/n.webm" "replace: and the new one too"
    _teardown
}

test_keep_play_and_paths() {
    _setup
    _check; _open bad
    _handle_health_video p; assert_equals "$LIB/$BAD " "$OPENED" "play: opens the video"
    _handle_health_video o; assert_equals "$LIB/$BAD folder" "$OPENED" "show: opens its folder"
    _handle_health_video k
    assert_equals "dup low short " "$(_kinds)" "keep: it leaves the list"
    _health_load; assert_equals "dup low short " "$(_kinds)" "keep: for good"
    assert_file_exists "$LIB/$BAD" "keep: the video stays"
    mkdir "$TEST_TMPDIR/a b"; touch "$TEST_TMPDIR/a b/c d.mp4"
    assert_equals "$TEST_TMPDIR/a b/c d.mp4" "$(_health_typed_path "$TEST_TMPDIR/a\\ b/c\\ d.mp4")" "path: backslashes from a Mac"
    assert_equals "$TEST_TMPDIR/a b/c d.mp4" "$(_health_typed_path "\"$TEST_TMPDIR/a b/c d.mp4\" ")" "path: quotes"
    assert_equals "$HOME/x.mp4" "$(_health_typed_path '~/x.mp4')" "path: the home folder"
    _teardown
}

test_online_only_is_not_opened_again() {
    _setup
    truncate -s 5000 "$TEST_TMPDIR/sparse" 2>/dev/null
    if [[ "$(stat -c %b "$TEST_TMPDIR/sparse" 2>/dev/null)" == 0 ]]; then
        _check; ONLINE_CHECK=always
        # both went online-only after the check: same size and date, nothing on the disk
        local f size
        for f in "$LIB/Good/a.mp4" "$LIB/Good/b.mp4"; do
            touch -r "$f" "$TEST_TMPDIR/when"; size="$(wc -c < "$f")"
            truncate -s 0 "$f"; truncate -s "$size" "$f"; touch -r "$TEST_TMPDIR/when" "$f"
        done
        cmp() { echo read >> "$TEST_TMPDIR/reads"; command cmp "$@"; }
        _open dup; _handle_health_video 1
        unset -f cmp
        assert_file_not_exists "$TEST_TMPDIR/reads" "online: copies are not compared, which would download them"
        assert_file_exists "$LIB/Good/b.mp4" "online: nor moved"
        _health_describe "$LIB/Good/a.mp4"
        assert_equals "online" "$HEALTH_NOW_STATE" "online: not looked at again"
    fi
    _teardown
}
