#!/usr/bin/env bash
# Integration tests for lib/sort.sh: sorting new videos into star and studio folders.

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh"
load_vmgr_core
for _m in utils.sh file-ops.sh organize.sh sort.sh; do load_module_under_test "$_m"; done

_setup() {
    TEST_TMPDIR="$(mktemp -d)"; D="$TEST_TMPDIR"
    mkdir -p "$D/in/sub" "$D/undo" "$D/Stars/Jane Doe" "$D/Stars/Ann Lee" "$D/Stars/Ann" \
        "$D/Series/Bang" "$D/Series/Big Studio" "$D/Series/Jane" "$D/Series/Full"
    UNDO_LOG_DIR="$D/undo"; UNDO_CURRENT_LOG=""; ENABLE_UNDO=true; DRY_RUN=false; INTERACTIVE=false
}
_teardown() { rm -rf "$TEST_TMPDIR"; }
# a video from an hour ago, so it does not count as still downloading
_old() { local f; for f in "$@"; do echo "$f" > "$D/in/$f"; touch -t 202001020304 "$D/in/$f"; done; }
_sort() { sort_incoming "$D/in" "$D/Stars" "$D/Series" "$@" 2>&1; }
_where() { (cd "$D" && find . -type f -name "$1" | sed 's|^\./||'); }

test_sort_star_first_then_studio() {
    _setup
    _old "[BigStudio] 2026-01-02 Jane Doe One.mp4" "[Big.Studio] two.mp4" "bigstudio.26.01.02.some.one.mp4" \
         "jane_doe three.mp4" "JaneDoe four.mp4" "[X] Bob And Ann Lee five.mp4" "sub/[BigStudio] six.mp4"
    _sort true >/dev/null
    assert_equals "Stars/Jane Doe/[BigStudio] 2026-01-02 Jane Doe One.mp4" "$(_where '*One.mp4')" "sort: the star comes before the studio"
    assert_equals "Series/Big Studio/[Big.Studio] two.mp4" "$(_where '*two.mp4')" "sort: studio, whatever the spaces and dots"
    assert_equals "Series/Big Studio/bigstudio.26.01.02.some.one.mp4" "$(_where 'bigstudio*')" "sort: studio in a dotted release name"
    assert_equals "Stars/Jane Doe/jane_doe three.mp4" "$(_where '*three.mp4')" "sort: star with an underscore"
    assert_equals "Stars/Jane Doe/JaneDoe four.mp4" "$(_where '*four.mp4')" "sort: star in one word"
    assert_equals "Stars/Ann Lee/[X] Bob And Ann Lee five.mp4" "$(_where '*five.mp4')" "sort: the longer name wins"
    assert_equals "Series/Big Studio/[BigStudio] six.mp4" "$(_where '*six.mp4')" "sort: videos in subfolders too"
    _teardown
}

test_sort_leaves_what_does_not_match() {
    _setup
    _old "[Gangbangcreampie] a.mp4" "[BangBus] b.mp4" "[X] Annabel c.mp4" "Jane d.mp4" "[Full] e.mp4" "Big Studio f.mp4"
    _sort true >/dev/null
    assert_equals "6" "$(find "$D/in" -type f | wc -l | tr -d ' ')" "sort: part of a word, a guessable studio or no tag is not a match"
    echo x > "$D/Series/Bang/[BangBus] before.mp4"
    _sort true >/dev/null
    assert_equals "Series/Bang/[BangBus] b.mp4" "$(_where '*b.mp4')" "sort: a longer tag follows videos put there before"
    assert_equals "3|4" "$(ls "$D/Stars" | wc -l | tr -d ' ')|$(ls "$D/Series" | wc -l | tr -d ' ')" "sort: no folder is made"
    _teardown
}

test_sort_is_careful() {
    _setup
    local out
    _old "[X] Jane Doe a.mp4" "[X] Jane Doe b.mp4"
    echo mine > "$D/Stars/Jane Doe/[X] Jane Doe a.mp4"
    echo new > "$D/in/[X] Jane Doe c.mp4"
    out="$(_sort false)"
    assert_contains "1 by star" "$out" "sort: the report counts"
    assert_equals "3" "$(find "$D/in" -type f | wc -l | tr -d ' ')" "sort: and moves nothing"
    DRY_RUN=true; _sort true >/dev/null; DRY_RUN=false
    assert_equals "3" "$(find "$D/in" -type f | wc -l | tr -d ' ')" "sort: nor does a dry run"
    _sort true >/dev/null
    assert_equals "mine" "$(cat "$D/Stars/Jane Doe/[X] Jane Doe a.mp4")" "sort: nothing is overwritten"
    assert_file_exists "$D/in/dupes/[X] Jane Doe a.mp4" "sort: the one that would goes to dupes"
    _old "[X] Jane Doe a.mp4"; _sort true >/dev/null
    assert_file_exists "$D/in/dupes/[X] Jane Doe a (2).mp4" "sort: and dupes keeps both of two"
    _sort true >/dev/null
    assert_equals "2" "$(ls "$D/in/dupes" | wc -l | tr -d ' ')" "sort: what is in dupes stays there"
    assert_file_exists "$D/in/[X] Jane Doe c.mp4" "sort: one that may still be downloading is left"
    assert_file_exists "$D/Stars/Jane Doe/[X] Jane Doe b.mp4" "sort: the other is moved"
    _teardown
}

test_sort_asks_brings_subtitles_and_undoes() {
    _setup
    _old "Jane Doe 1.mp4" "Jane Doe 2.mp4"; echo s > "$D/in/Jane Doe 1.en.srt"
    ask_yes_no() { return 0; }
    ui_ask() { printf -v "$1" '%s' "2"; }
    _sort_here() { sort_incoming "$D/in" "$D/Stars" "$D/Series" true true >/dev/null 2>&1; }
    _sort_here
    assert_equals "Stars/Jane Doe/Jane Doe 1.en.srt" "$(_where '*.srt')" "sort: subtitles come along"
    assert_equals "in/Jane Doe 2.mp4" "$(_where '*2.mp4')" "sort: a number can be left out"
    UNDO_CURRENT_LOG=""; undo_last_operation >/dev/null 2>&1
    assert_equals "in/Jane Doe 1.en.srt in/Jane Doe 1.mp4" "$(_where 'Jane Doe 1*' | LC_ALL=C sort | paste -sd' ' -)" "sort: undo puts both back"
    _teardown
}

test_sort_groups_what_has_no_folder() {
    _setup
    local i
    for i in 1 2 3 4 5; do _old "[NewSite] 2026-01-0$i Title $i.mp4" "[Other] 2026-01-0$i in the $i.mp4"; done
    _sort true >/dev/null
    assert_equals "10" "$(find "$D/in" -maxdepth 1 -type f | wc -l | tr -d ' ')" "sort groups: five are not enough"
    _old "newsite.26.01.06.title.six.mp4" "[Other] 2026-01-06 in the 6.mp4"
    for i in 1 2 3 4 5; do _old "[Site$i] 2026-02-0$i Luna Star $i.mp4"; done
    _old "[NewSite] 2026-03-01 Bob Meets Luna Star.mp4" "[Site1] 2026-02-09 My Way.mp4"
    _sort true >/dev/null
    assert_equals "6" "$(ls "$D/in/NewSite" | wc -l | tr -d ' ')" "sort groups: six of a studio get a folder, spelled as most are"
    assert_equals "6" "$(ls "$D/in/Luna Star" | wc -l | tr -d ' ')" "sort groups: six of a star too, whoever the studio"
    assert_equals "6" "$(ls "$D/in/Other" | wc -l | tr -d ' ')" "sort groups: words like in the are no star"
    assert_file_exists "$D/in/[Site1] 2026-02-09 My Way.mp4" "sort groups: the rest stays"
    _old "[NewSite] 2026-04-01 late.mp4"; _sort true >/dev/null
    assert_file_exists "$D/in/NewSite/[NewSite] 2026-04-01 late.mp4" "sort groups: one more joins the folder that is there"
    mkdir "$D/Stars/Luna Star"; _sort true >/dev/null
    assert_equals "6" "$(ls "$D/Stars/Luna Star" | wc -l | tr -d ' ')" "sort groups: once the star has a folder they move on to it"
    _teardown
}
