#!/usr/bin/env bash
# Integration tests for lib/movies.sh: details, names, new movies and library health

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh"
load_vmgr_core
for _m in utils.sh covers.sh movies.sh duplicates.sh organize.sh; do load_module_under_test "$_m"; done

_setup() {
    TEST_TMPDIR="$(cd "$(mktemp -d)" && pwd -P)"
    LOG_DIR="$TEST_TMPDIR/logs"; UNDO_LOG_DIR="$TEST_TMPDIR/undo"; UNDO_CURRENT_LOG=""; mkdir -p "$UNDO_LOG_DIR"
    LIB="$TEST_TMPDIR/lib"; mkdir -p "$LIB"
    TPDB_CACHE=(); TPDB_CHOSEN=(); TPDB_ASKED=0; TPDB_CHOOSE=false; TPDB_TOKEN=tok
    COVER_FETCH_DELAY=0; COVER_FILENAMES=folder.jpg; MOVIE_NAME_PATTERN="{title} ({year})"
    DRY_RUN=false; ENABLE_UNDO=true; FAKE_CODE=200; reset_statistics
    curl() {
        local out="" url="" q="" prev="" a
        for a in "$@"; do
            [[ "$prev" == -o ]] && out="$a"; [[ "$a" == https://* ]] && url="$a"; [[ "$a" == q=* ]] && q="${a#q=}"
            prev="$a"
        done
        case "$url" in
            */movies) cat > /dev/null; echo "$q" >> "$TEST_TMPDIR/asked"
                jq -n '
                  def m($i; $t; $d): {id: "00000000-0000-0000-0000-00000000000\($i)", title: $t, date: $d, duration: 5400, description: "A & <B>",
                      site: {name: "Studio & Co"}, directors: [{name: "Dee"}], tags: [{name: "Tag"}],
                      performers: [{name: "Al", parent: {name: "Alice"}}, {name: "Bob", parent: null}],
                      background: {full: "https://cdn.theporndb.net/f\($i).jpg"}, background_back: {full: ""}};
                  {data: [m(1; "Rocco: The Movie\u0027s 6"; "2025-06-21"), m(2; "Twice"; "2001-01-01"), m(3; "Twice"; "2009-01-01"), m(4; "No Date"; "1970-01-01")]}' > "$out" ;;
            */movies/*) cat > /dev/null; jq -n --arg id "${url##*/}" '{data: {id: $id, title: "By Id", date: "2011-01-01"}}' > "$out" ;;
            *) printf '\xff\xd8\xff%s' "${url##*/}" > "$out" ;;
        esac
        printf '%s' "$FAKE_CODE"
    }
}
_teardown() { unset -f curl; DRY_RUN=false; TPDB_TOKEN=""; [[ -n "$TEST_TMPDIR" && -d "$TEST_TMPDIR" ]] && rm -rf "$TEST_TMPDIR"; }
_movie() { mkdir -p "$LIB/$1"; echo "v$1" > "$LIB/$1/$2"; }
NEW="Rocco - The Movie's 6 (2025)"

test_details_are_saved_for_media_centers() {
    _setup
    _movie "Rocco The Movies 06" x.mp4; _movie Unknown u.mp4
    local out f="$LIB/Rocco The Movies 06/movie.nfo"
    movie_details "$LIB" > "$TEST_TMPDIR/out" 2>&1; out="$(cat "$TEST_TMPDIR/out")"
    assert_contains "<title>Rocco: The Movie's 6</title>" "$(cat "$f" 2>/dev/null)" "details: title"
    assert_contains "<year>2025</year>" "$(cat "$f")" "details: year"
    assert_contains "<plot>A &amp; &lt;B&gt;</plot>" "$(cat "$f")" "details: special characters are escaped"
    assert_contains "<name>Alice</name>" "$(cat "$f")" "details: cast by main name"
    assert_contains "<runtime>90</runtime>" "$(cat "$f")" "details: runtime in minutes"
    if command -v python3 >/dev/null 2>&1; then
        assert_exits_zero "python3 -c 'import sys,xml.dom.minidom as m; m.parse(sys.argv[1])' '${f//\'/\'\\\'\'}'" "details: valid XML"
    fi
    assert_contains "no match found" "$out" "details: an unknown movie is reported"
    assert_file_not_exists "$LIB/Unknown/movie.nfo" "details: and gets no file"
    assert_equals "2:1:1" "${STATS[movies_checked]}:${STATS[movies_info]}:${STATS[movies_nomatch]}" "details: counts"
    echo mine > "$f"; movie_details "$LIB" >/dev/null 2>&1
    assert_equals "mine" "$(cat "$f")" "details: an existing file is kept"
    _teardown
}

test_saved_details_settle_the_match() {
    _setup
    _movie Twice t.mp4
    printf '<movie>\n  <uniqueid type="theporndb" default="true">00000000-0000-0000-0000-000000000009</uniqueid>\n</movie>\n' > "$LIB/Twice/movie.nfo"
    movie_rename "$LIB" true >/dev/null 2>&1
    assert_file_exists "$LIB/By Id (2011)/By Id (2011).mp4" "saved id: used instead of an unclear name"
    _teardown
}

test_rename_previews_then_renames_and_undoes() {
    _setup
    _movie "Rocco The Movies 6" "rocco.the.movies.6.1080p.mp4"
    echo s > "$LIB/Rocco The Movies 6/rocco.the.movies.6.1080p.en.srt"; echo c > "$LIB/Rocco The Movies 6/folder.jpg"
    movie_rename "$LIB" false >/dev/null 2>&1
    assert_file_exists "$LIB/Rocco The Movies 6/rocco.the.movies.6.1080p.mp4" "rename: a preview changes nothing"
    movie_rename "$LIB" true > "$TEST_TMPDIR/out" 2>&1
    assert_not_contains "Already" "$(cat "$TEST_TMPDIR/out")" "rename: a renamed folder is not also called right already"
    assert_file_exists "$LIB/$NEW/$NEW.mp4" "rename: folder and video"
    assert_file_exists "$LIB/$NEW/$NEW.en.srt" "rename: the subtitle follows"
    assert_file_exists "$LIB/$NEW/folder.jpg" "rename: other files keep their name"
    reset_statistics; movie_rename "$LIB" true >/dev/null 2>&1
    assert_equals "0" "${STATS[movies_renamed]}" "rename: nothing left to do"
    undo_organize_operation >/dev/null 2>&1
    assert_file_exists "$LIB/Rocco The Movies 6/rocco.the.movies.6.1080p.mp4" "undo: folder and video are back"
    assert_file_exists "$LIB/Rocco The Movies 6/rocco.the.movies.6.1080p.en.srt" "undo: subtitle too"
    assert_file_not_exists "$LIB/$NEW" "undo: nothing left behind"
    _teardown
}

test_rename_never_overwrites() {
    _setup
    _movie "Rocco The Movies 6" a.mp4; _movie "$NEW" mine.mp4
    movie_rename "$LIB" true >/dev/null 2>&1
    assert_file_exists "$LIB/Rocco The Movies 6/a.mp4" "rename: a taken name is left alone"
    assert_equals "$NEW.mp4" "$(ls "$LIB/$NEW")" "rename: the existing folder keeps its own video"
    _teardown
}

test_rename_without_a_year_and_unclear_matches() {
    _setup
    _movie "no date" a.mp4; _movie Twice b.mp4; _movie "Twice (2009)" c.mp4
    movie_rename "$LIB" true > "$TEST_TMPDIR/out" 2>&1
    assert_file_exists "$LIB/No Date/No Date.mp4" "rename: a placeholder date is not used"
    assert_file_exists "$LIB/Twice/b.mp4" "rename: two possible movies are not guessed"
    assert_contains "2 titles match" "$(cat "$TEST_TMPDIR/out")" "rename: and that is said"
    assert_file_exists "$LIB/Twice (2009)/Twice (2009).mp4" "rename: a year settles it"
    _teardown
}

test_choosing_an_unclear_match() {
    _setup
    _movie Twice b.mp4
    TPDB_CHOOSE=true
    ui_pick() { printf -v "$1" 2; }
    movie_rename "$LIB" false >/dev/null 2>&1
    ui_pick() { echo asked >> "$TEST_TMPDIR/again"; printf -v "$1" s; }
    movie_rename "$LIB" true >/dev/null 2>&1
    unset -f ui_pick
    assert_file_exists "$LIB/Twice (2009)/Twice (2009).mp4" "choose: the picked movie is used"
    assert_file_not_exists "$TEST_TMPDIR/again" "choose: the preview's answer is remembered"
    _teardown
}

test_new_movie_from_a_loose_download() {
    _setup
    echo v > "$LIB/Rocco.The.Movies.6.2025.1080p.WEB-DL.x264-GRP.mp4"; echo s > "$LIB/Rocco.The.Movies.6.2025.1080p.WEB-DL.x264-GRP.srt"
    echo v > "$LIB/holiday clip.mp4"
    DRY_RUN=true; movie_new "$LIB" >/dev/null 2>&1; DRY_RUN=false
    assert_equals "3" "$(find "$TEST_TMPDIR/lib" -mindepth 1 | wc -l | tr -d ' ')" "new: a dry run changes nothing"
    movie_new "$LIB" >/dev/null 2>&1
    assert_file_exists "$LIB/$NEW/$NEW.mp4" "new: the video gets its folder and name"
    assert_file_exists "$LIB/$NEW/$NEW.srt" "new: with its subtitle"
    assert_file_exists "$LIB/$NEW/movie.nfo" "new: details"
    assert_contains "f1.jpg" "$(cat "$LIB/$NEW/folder.jpg" 2>/dev/null)" "new: cover"
    assert_file_exists "$LIB/holiday clip.mp4" "new: an unknown loose video stays put"
    undo_organize_operation >/dev/null 2>&1
    assert_file_exists "$LIB/Rocco.The.Movies.6.2025.1080p.WEB-DL.x264-GRP.mp4" "new: undo puts the video back"
    _teardown
}

test_new_movie_folder_and_refused_token() {
    _setup
    _movie "Rocco The Movies 6" a.mp4; mkdir -p "$LIB/Rocco The Movies 6/Subs"; echo s > "$LIB/Rocco The Movies 6/Subs/en.srt"
    FAKE_CODE=401; movie_new "$LIB/Rocco The Movies 6" >/dev/null 2>&1
    assert_equals "1" "$?" "new: a refused token is a failure"
    assert_file_exists "$LIB/Rocco The Movies 6/a.mp4" "new: and nothing is touched"
    FAKE_CODE=200; movie_new "$LIB/Rocco The Movies 6" >/dev/null 2>&1
    assert_file_exists "$LIB/$NEW/Subs/en.srt" "new: a folder with a Subs folder is one movie"
    _teardown
}

test_health_finds_problems() {
    _setup
    command -v ffmpeg >/dev/null 2>&1 || { _teardown; return 0; }
    mkdir -p "$LIB/Good" "$LIB/Bad"
    ffmpeg -v error -f lavfi -i "testsrc=size=1280x720:rate=5:duration=60" -g 5 -c:v libx264 -preset ultrafast -movflags +faststart "$LIB/Good/good.mp4" </dev/null 2>/dev/null ||
        { _teardown; return 0; }
    cp "$LIB/Good/good.mp4" "$LIB/Bad/copy.mp4"
    echo junk > "$LIB/Bad/broken.mp4"
    head -c "$(( $(wc -c < "$LIB/Good/good.mp4") / 2 ))" "$LIB/Good/good.mp4" > "$LIB/Bad/cut.mp4"
    ffmpeg -v error -f lavfi -i "testsrc=size=320x240:rate=5:duration=2" -c:v libx264 "$LIB/Good/small.mp4" </dev/null 2>/dev/null
    touch "$LIB/Good/folder.jpg" "$LIB/Good/good.srt"
    library_health "$LIB" > "$TEST_TMPDIR/out" 2>&1
    local r; r="$(cat "$LOG_DIR"/health-reports/*.txt)"
    assert_contains $'cannot be read (1)\n  Bad/broken.mp4' "$r" "health: unreadable video"
    assert_contains $'cut short (1)\n  Bad/cut.mp4' "$r" "health: cut-short video"
    assert_contains "duplicates (1)" "$r" "health: duplicate"
    assert_contains "Good/small.mp4 (320x240)" "$r" "health: low resolution"
    assert_contains $'without a cover (1)\n  Bad' "$r" "health: missing cover"
    assert_contains "without a subtitle file (4)" "$r" "health: missing subtitles"
    _teardown
}

test_accents_survive_without_a_locale() {
    # as cron runs it
    local out
    out="$(env -u LC_CTYPE -u LANG LC_ALL=C HOME="$(mktemp -d)" bash -c 'source "$1/lib/core.sh"; x=$'"'\\xc3\\xa9'"'t; printf %s "${x:0:1}"' _ "$VMGR_ROOT" 2>&1)"
    assert_equals "é" "$out" "locale: letters are not split"
}
