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

test_photos_rule_for_turning() {
    command -v python3 >/dev/null 2>&1 || return 0
    local out
    # the rule itself needs neither numpy nor the model
    out="$(PYTHONDONTWRITEBYTECODE=1 python3 - "$VMGR_ROOT/lib" <<'PY'
import sys
from unittest.mock import MagicMock
sys.modules["numpy"] = sys.modules["onnxruntime"] = MagicMock()
sys.path.insert(0, sys.argv[1])
from photo_look import decide
L, O, R = ("left", .92), ("ok", .92), ("right", .92)
for looks in ([O], [("ok", .5)], [("ok", .5)] * 4, [L], [L] * 3, [L] * 4, [L, R], [L, L, L, O], [("ok", .5), L], [L, ("left", .7)]):
    print(decide(looks), end=" ")
PY
)"
    assert_equals "ok None ok None None left unsure unsure unsure unsure " "$out" "look rule: one clear look for upright, four clear and the same for a turn"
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

# Stand-in for the model: FAKE holds "INDEX VERDICT" pairs, one per line
_fake_look() {
    PHOTO_PREVIEW_DIR="$TEST_TMPDIR/check"; PHOTO_MODEL="$TEST_TMPDIR/model"; echo x > "$PHOTO_MODEL"
    _photo_find_python() { PHOTO_PYTHON=_fake_python; }
    _fake_python() { cat > /dev/null; tr ' ' '\t' <<< "$FAKE"; }
    gallery_open() { OPENED="$1"; }
}

test_photos_look_turns_what_the_model_says() {
    _setup; _fake_look
    local n before; for n in a b c d e; do _photo "$D/$n.jpg" 1; done
    _photo "$D/f.jpg" 6
    before="$(cat "$D/a.jpg" "$D/e.jpg" | cksum)"
    FAKE=$'0 ok\n1 right\n2 left\n3 down\n4 unsure'
    turn_sideways_photos "$D" true false false true > "$TEST_TMPDIR/out" 2>&1
    assert_equals "32x64 red" "$(_look "$D/b.jpg")" "look: turned right, though its note says upright"
    assert_equals "32x64 blue" "$(_look "$D/c.jpg")" "look: turned left"
    assert_equals "64x32 blue" "$(_look "$D/d.jpg")" "look: turned upside down"
    assert_equals "32x64 red" "$(_look "$D/f.jpg")" "look: the one with a note is turned once"
    assert_equals "$before" "$(cat "$D/a.jpg" "$D/e.jpg" | cksum)" "look: upright and unsure photos untouched"
    assert_contains "3 photos to turn, 1 unsure one left alone" "$(cat "$TEST_TMPDIR/out")" "look: says what it found"
    UNDO_CURRENT_LOG=""; undo_last_operation >/dev/null 2>&1
    assert_equals "64x32 red" "$(_look "$D/b.jpg")" "look: undo brings them back"
    _teardown
}

test_photos_look_leaves_out_numbers() {
    _setup; _fake_look
    local n; for n in a b c; do _photo "$D/$n.jpg" 1; done
    FAKE=$'0 right\n1 right\n2 right'
    ask_yes_no() { return 0; }
    ui_ask() { printf -v "$1" '%s' "2, 9"; }
    OPENED=""; turn_sideways_photos "$D" true false true >/dev/null 2>&1
    assert_contains "index.html" "$OPENED" "look: the page opens before anything is turned"
    assert_equals "32x64 red" "$(_look "$D/a.jpg")" "look: number 1 is turned"
    assert_equals "64x32 red" "$(_look "$D/b.jpg")" "look: number 2 is left alone"
    assert_equals "32x64 red" "$(_look "$D/c.jpg")" "look: number 3 is turned"
    assert_equals "no" "$([[ -e "$PHOTO_PREVIEW_DIR" ]] && echo yes || echo no)" "look: the small copies are removed"
    _teardown
}

test_photos_look_that_stops_changes_nothing() {
    _setup; _fake_look
    local rc=0; _photo "$D/a.jpg" 1; _photo "$D/b.jpg" 1
    FAKE=$'0 right'
    turn_sideways_photos "$D" true false false true >/dev/null 2>&1 || rc=$?
    assert_equals "1|64x32 red" "$rc|$(_look "$D/a.jpg")" "look: stopped halfway, nothing is turned"
    FAKE=$'0 right\n1 ok'; DRY_RUN=true
    turn_sideways_photos "$D" true false false true >/dev/null 2>&1; DRY_RUN=false
    assert_equals "64x32 red" "$(_look "$D/a.jpg")" "look: a dry run turns nothing"
    _teardown
}

test_photos_wrong_model_is_not_kept() {
    _setup
    PHOTO_MODEL="$TEST_TMPDIR/m/model.onnx"
    local rc=0
    curl() { while [[ "$1" != -o ]]; do shift; done; echo bad > "$2"; }
    _photo_get_model false >/dev/null 2>&1 || rc=$?
    unset -f curl
    assert_equals "1|" "$rc|$(ls "$TEST_TMPDIR/m")" "look: a model that is not the expected file is thrown away"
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
