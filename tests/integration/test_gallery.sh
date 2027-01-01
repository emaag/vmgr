#!/usr/bin/env bash
# Tests for lib/gallery.sh (poster wall, home screen numbers) and the looks in lib/theme.sh

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh"
load_vmgr_core
for _m in utils.sh theme.sh covers.sh movies.sh duplicates.sh browser.sh organize.sh reddit.sh gallery.sh; do load_module_under_test "$_m"; done

_setup() {
    TEST_TMPDIR="$(cd "$(mktemp -d)" && pwd -P)"
    LOG_DIR="$TEST_TMPDIR/logs"; LIB="$TEST_TMPDIR/lib"; mkdir -p "$LOG_DIR" "$LIB"
    UI_PREFS_FILE="$TEST_TMPDIR/conf/look"; COVER_FILENAMES=folder.jpg; COVER_BACK_FILENAME=2.jpg; reset_statistics
    mkdir -p "$LIB/Rough & 100% #1 (2019)" "$LIB/Set/Plain (2020)" "$LIB/Notes"
    echo v > "$LIB/Rough & 100% #1 (2019)/a.mp4"; echo vv > "$LIB/Set/Plain (2020)/b.mkv"; echo n > "$LIB/Notes/n.txt"
    printf 'JPEGDATA' > "$LIB/Rough & 100% #1 (2019)/Folder.JPG"
    cat > "$LIB/Rough & 100% #1 (2019)/movie.nfo" <<'X'
<movie>
  <title>A &amp;amp; &lt;/script&gt; Title</title>
  <year>2018</year>
  <runtime>95</runtime>
  <plot>First line.
Second &quot;line&quot;.</plot>
  <studio>Big Studio</studio>
  <genre>Drama</genre>
  <actor>
    <name>Ann Actor</name>
  </actor>
  <actor><name>Bo Player</name></actor>
</movie>
X
}
_teardown() { [[ -n "$TEST_TMPDIR" && -d "$TEST_TMPDIR" ]] && rm -rf "$TEST_TMPDIR"; ui_set_theme ocean; }
_data() { sed -n '/id="data">/,/<\/script>/p' "$GALLERY_FILE" | sed '1d;$d'; }

test_poster_wall() {
    _setup
    if ! command -v jq >/dev/null 2>&1; then assert_equals 1 1 "gallery: skipped (no jq)"; _teardown; return; fi
    local before data; before="$(find "$LIB" | sort)"
    ffmpeg() { return 1; }          # covers go in as they are
    library_gallery "$LIB" >/dev/null 2>&1; data="$(_data)"
    unset -f ffmpeg
    assert_file_exists "$GALLERY_FILE" "gallery: page written"
    assert_equals "2" "${STATS[gallery_movies]}" "gallery: only folders with a video"
    _is() { assert_equals "$2" "$(jq -r "$1" <<< "$data" | tr -d '\r')" "gallery: $3"; }
    _is '.movies[0].title' 'A &amp; </script> Title' "title is decoded once"
    _is '.movies[0].plot' $'First line.\nSecond "line".' "a plot of several lines"
    _is '.movies[0].cast | join(",")' 'Ann Actor,Bo Player' "cast"
    _is '.movies[0] | "\(.year) \(.minutes) \(.studio) \(.tags[0])"' '2018 95 Big Studio Drama' "details"
    _is '.movies[0].front' "data:image/jpeg;base64,$(printf JPEGDATA | base64)" "cover is inside the page, any case"
    _is '.movies[1] | "\(.title)|\(.year)|\(.front)|\(.size)"' 'Plain|2020||3' "without details the folder name counts"
    assert_contains 'Rough%20%26%20100%25%20%231%20(2019)/a.mp4' "$(jq -r '.movies[0].url' <<< "$data" | sed 's/%28/(/g;s/%29/)/g')" "gallery: the link to the video is escaped"
    assert_not_contains '</script> Title' "$(cat "$GALLERY_FILE")" "gallery: a title cannot end the script"
    assert_not_contains 'http' "$(sed '/id="data">/,/<\/script>/d' "$GALLERY_FILE")" "gallery: nothing is loaded from the internet"
    assert_equals "$before" "$(find "$LIB" | sort)" "gallery: the library is not touched"
    rm -rf "$LIB"; mkdir "$LIB"; library_gallery "$LIB" >/dev/null 2>&1
    assert_equals "" "$GALLERY_FILE" "gallery: no page for an empty folder"
    _teardown
}

test_home_screen_numbers() {
    _setup
    assert_contains "To see your library here" "$(show_library_glance)" "home: says how to choose a library"
    ui_pref_set library "$LIB"
    assert_contains "Counting" "$(show_library_glance)" "home: not counted yet"
    library_stats "$LIB"
    local out; out="$(show_library_glance)"
    assert_contains "2 movies" "$out" "home: movies"
    assert_equals "2" "$(grep -c '1 of 2' <<< "$out")" "home: covers and details"
    ui_pref_set library "$TEST_TMPDIR/gone"
    assert_contains "not connected" "$(show_library_glance)" "home: a drive that is not there"
    _teardown
}

test_preferences_and_themes() {
    _setup
    assert_equals "" "$(ui_pref theme)" "looks: nothing saved at first"
    ui_pref_set theme neon; ui_pref_set library "/a b=c"; ui_pref_set theme gold
    assert_equals "gold|/a b=c" "$(ui_pref theme)|$(ui_pref library)" "looks: saved, replaced, others kept"
    ui_set_theme nonsense; assert_equals "1" "$?" "themes: an unknown name is refused"
    local t bad=""
    for t in "${UI_THEMES[@]}"; do ui_set_theme "$t" || bad+="$t "; done
    assert_equals "" "$bad" "themes: all of them load"
    assert_equals "$(printf '1 file|2 files|0 files|2 copies')" "$(plural 1 file)|$(plural 2 file)|$(plural 0 file)|$(plural 2 copy copies)" "plural"
    assert_equals "gold" "$( TERM=xterm-256color HOME="$TEST_TMPDIR" UI_PREFS_FILE="$UI_PREFS_FILE" bash -c 'source "$1/core.sh"; source "$1/theme.sh"; echo "$UI_THEME"' _ "$LIB_DIR")" "themes: remembered next time"
    _teardown
}

test_finish_card_bar_and_next_step() {
    local out
    out="$(ui_summary_card Check 1s 0 "%With a cover" 3/4 | sed $'s/\033\\[[0-9;]*m//g')"
    assert_contains "3 of 4" "$out" "card: bar with its numbers"
    _next() { echo "NEXT RAN"; }
    assert_contains "NEXT RAN" "$(ui_pause_next W "Poster wall" _next <<< w)" "next step: its key runs it"
    assert_not_contains "NEXT RAN" "$(ui_pause_next W "Poster wall" _next <<< x)" "next step: another key does not"
}

test_titles_ignore_leading_zeros() {
    assert_equals "movie6|7bond10|movie100" "$(_cover_norm "Movie 06")|$(_cover_norm "007 Bond 0010")|$(_cover_norm "Movie 100")" "titles: leading zeros"
}

test_cover_in_a_folder_with_percent() {
    _setup
    if command -v ffmpeg >/dev/null 2>&1; then
        local d="$LIB/Now 100% (2020)"; mkdir -p "$d"
        ffmpeg -v error -y -f lavfi -i "color=red:s=64x64:d=1" -frames:v 1 "$TEST_TMPDIR/in.jpg" </dev/null
        _cover_encode "$TEST_TMPDIR/in.jpg" "$d/folder.jpg" >/dev/null 2>&1
        assert_file_exists "$d/folder.jpg" "covers: a % in the folder name"
    else assert_equals 1 1 "covers: % skipped (no ffmpeg)"; fi
    _teardown
}
