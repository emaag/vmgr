#!/usr/bin/env bash
# Integration tests for lib/photos.sh: finding and turning sideways photos.
# Needs exiftool and ImageMagick to make the photos; skipped without them.

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh"
load_vmgr_core
for _m in utils.sh file-ops.sh organize.sh photos.sh; do load_module_under_test "$_m"; done

# the helpers silence these; the tests read them
log_error() { echo "$*"; }
log_success() { echo "$*"; }

test_photos_says_what_is_missing() {
    local out
    out="$(command() { [[ "$2" == exiftool ]] && return 1; builtin command "$@"; }; turn_sideways_photos /tmp true 2>&1)"
    assert_contains "exiftool is needed" "$out" "photos: says exiftool is missing"
}

if ! command -v exiftool >/dev/null 2>&1 || ! command -v convert >/dev/null 2>&1 || on_windows_shell; then
    return 0 2>/dev/null || exit 0
fi

# _photo FILE ORIENTATION [WxH]: red left half, blue right half, as the sensor saw it
_photo() {
    local size="${3:-64x32}" w h; w="${size%x*}"; h="${size#*x}"
    convert -size "${w}x${h}" xc:blue -fill red -draw "rectangle 0,0 $(( w / 2 - 1 )),$h" -sampling-factor 2x2 -quality 90 jpeg:- > "$1"
    [[ -z "$2" ]] || exiftool -q -n -overwrite_original "-IFD0:Orientation=$2" -Model=TestCam "$1"
}
# size and the color of the top left corner: "32x64 red"
_look() {
    convert jpeg:- -format '%wx%h %[fx:p{4,4}.r>0.5?1:0]' info:- < "$1" | sed 's/1$/red/; s/0$/blue/'
}
_setup() {
    TEST_TMPDIR="$(mktemp -d)"; D="$TEST_TMPDIR/p"; mkdir -p "$D/sub" "$TEST_TMPDIR/undo"
    UNDO_LOG_DIR="$TEST_TMPDIR/undo"; UNDO_CURRENT_LOG=""; ENABLE_UNDO=true; DRY_RUN=false; INTERACTIVE=false
}
_teardown() { rm -rf "$TEST_TMPDIR"; }

test_photos_turns_every_kind() {
    _setup
    local o
    for o in 2 3 4 5 6 7 8; do _photo "$D/o$o.jpg" $o; done
    turn_sideways_photos "$D" true false >/dev/null 2>&1
    assert_equals "64x32 blue" "$(_look "$D/o2.jpg")" "photos: mirrored"
    assert_equals "64x32 blue" "$(_look "$D/o3.jpg")" "photos: upside down"
    assert_equals "64x32 red" "$(_look "$D/o4.jpg")" "photos: flipped"
    assert_equals "32x64 red" "$(_look "$D/o5.jpg")" "photos: mirrored and turned"
    assert_equals "32x64 red" "$(_look "$D/o6.jpg")" "photos: turned right"
    assert_equals "32x64 blue" "$(_look "$D/o7.jpg")" "photos: mirrored and turned the other way"
    assert_equals "32x64 blue" "$(_look "$D/o8.jpg")" "photos: turned left"
    assert_equals "1" "$(exiftool -n -s3 -IFD0:Orientation "$D/o6.jpg")" "photos: the note is cleared"
    assert_equals "TestCam" "$(exiftool -s3 -Model "$D/o6.jpg")" "photos: camera details are kept"
    assert_contains "No photo here says" "$(turn_sideways_photos "$D" true false 2>&1)" "photos: a second run finds nothing"
    _teardown
}

test_photos_leaves_the_rest_alone() {
    _setup
    _photo "$D/fine.jpg" 1; _photo "$D/none.jpg" ""; _photo "$D/sub/deep.jpg" 6
    _photo "$D/[a] it's \$5 100%.JPG" 6
    touch -t 202001020304 "$D/[a] it's \$5 100%.JPG"
    local before; before="$(cat "$D/fine.jpg" "$D/none.jpg" "$D/sub/deep.jpg" | cksum)"
    turn_sideways_photos "$D" true false >/dev/null 2>&1
    assert_equals "$before" "$(cat "$D/fine.jpg" "$D/none.jpg" "$D/sub/deep.jpg" | cksum)" "photos: upright, unmarked and subfolder photos untouched"
    assert_equals "32x64 red" "$(_look "$D/[a] it's \$5 100%.JPG")" "photos: a difficult name works"
    assert_equals "2020" "$(date -r "$D/[a] it's \$5 100%.JPG" +%Y)" "photos: the file date is kept"
    turn_sideways_photos "$D" true true >/dev/null 2>&1
    assert_equals "32x64 red" "$(_look "$D/sub/deep.jpg")" "photos: subfolders when asked"
    _teardown
}

test_photos_report_and_dry_run_change_nothing() {
    _setup
    _photo "$D/a.jpg" 6
    local before out; before="$(cksum < "$D/a.jpg")"
    out="$(turn_sideways_photos "$D" false false 2>&1)"
    assert_contains "turn right" "$out" "photos: the report says what is needed"
    DRY_RUN=true; turn_sideways_photos "$D" true false >/dev/null 2>&1; DRY_RUN=false
    ask_yes_no() { return 1; }
    turn_sideways_photos "$D" true false true >/dev/null 2>&1
    assert_equals "$before" "$(cksum < "$D/a.jpg")" "photos: report, dry run and No change nothing"
    _teardown
}

test_photos_undo_puts_the_original_back() {
    _setup
    _photo "$D/a.jpg" 6
    local before; before="$(cksum < "$D/a.jpg")"
    turn_sideways_photos "$D" true false >/dev/null 2>&1
    assert_equals "32x64 red" "$(_look "$D/a.jpg")" "photos undo: turned first"
    UNDO_CURRENT_LOG=""
    undo_last_operation >/dev/null 2>&1
    assert_equals "$before" "$(cksum < "$D/a.jpg")" "photos undo: the original is back, byte for byte"
    _teardown
}

test_photos_damaged_photo_is_left() {
    _setup
    _photo "$D/bad.jpg" 6 640x480
    head -c $(( $(wc -c < "$D/bad.jpg") - 300 )) "$D/bad.jpg" > "$D/cut.jpg"; rm "$D/bad.jpg"
    local before rc=0; before="$(cksum < "$D/cut.jpg")"
    turn_sideways_photos "$D" true false >/dev/null 2>&1 || rc=$?
    assert_equals "$before" "$(cksum < "$D/cut.jpg")" "photos: a damaged photo is left as it was"
    assert_equals "1" "$rc" "photos: and it is reported"
    assert_equals "cut.jpg" "$(ls -A "$D" | grep -v sub)" "photos: no leftovers"
    _teardown
}

test_photos_without_loss() {
    command -v jpegtran >/dev/null 2>&1 || return 0
    _setup
    _photo "$D/a.jpg" 6; _photo "$D/odd.jpg" 6 61x35
    local want; want="$(jpegtran -rotate 90 < "$D/a.jpg" | convert jpeg:- rgb:- | cksum)"
    turn_sideways_photos "$D" true false > "$TEST_TMPDIR/out" 2>&1
    assert_equals "$want" "$(convert jpeg:- rgb:- < "$D/a.jpg" | cksum)" "photos: the picture data is only rearranged"
    assert_contains "Turned 2 photos, 1 without any loss" "$(cat "$TEST_TMPDIR/out")" "photos: says how many lost nothing"
    assert_equals "35x61 red" "$(_look "$D/odd.jpg")" "photos: an odd size keeps its whole edge"
    _teardown
}
