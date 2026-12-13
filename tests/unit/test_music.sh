#!/usr/bin/env bash
# Unit tests for the pure helpers in lib/music.sh (tag parsing, name cleaning,
# destination paths). No audio files needed.

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh"
load_vmgr_core
load_module_under_test "music.sh"

_tags() { _music_reset_tags; local kv; for kv in "$@"; do _music_take_tag "${kv%%=*}" "${kv#*=}"; done; }

test_music_tag_keys_are_case_insensitive() {
    _tags "ARTIST=Nina" "Album=Pastel Blues" "TITLE=Sinnerman" "TRACKNUMBER=3" "album_artist=Nina Simone"
    assert_equals "Nina" "$MUSIC_ARTIST" "tags: ARTIST"
    assert_equals "Pastel Blues" "$MUSIC_ALBUM" "tags: Album"
    assert_equals "3" "$MUSIC_TRACK" "tags: TRACKNUMBER"
    assert_equals "Nina Simone" "$MUSIC_ALBUMARTIST" "tags: album_artist"
}

test_music_track_and_disc_take_the_number_before_the_slash() {
    _tags "track=07/12" "disc=2/3"
    assert_equals "7" "$MUSIC_TRACK" "tags: 07/12 -> 7 (no octal trap)"
    assert_equals "2" "$MUSIC_DISC" "tags: disc 2/3 -> 2"
}

test_music_year_comes_from_a_full_date() {
    _tags "date=1993-07-05"
    assert_equals "1993" "$MUSIC_YEAR" "tags: year from date"
}

test_music_non_numeric_track_is_ignored() {
    _tags "track=A1"
    assert_equals "" "$MUSIC_TRACK" "tags: junk track ignored"
}

test_music_first_value_wins_and_control_characters_go() {
    _tags "artist=First" "artist=Second"
    assert_equals "First" "$MUSIC_ARTIST" "tags: first artist wins"
    _tags $'title=Two\nLines\tHere'
    assert_equals "TwoLinesHere" "$MUSIC_TITLE" "tags: newline and tab dropped"
}

test_music_clean_name_replaces_illegal_characters() {
    assert_equals "AC-DC" "$(_music_clean_name 'AC/DC')" "clean: slash"
    assert_equals "What- Is This-" "$(_music_clean_name 'What: Is This?')" "clean: colon and question mark"
    assert_equals "Dots" "$(_music_clean_name '...Dots...')" "clean: leading and trailing dots"
    assert_equals "a b" "$(_music_clean_name 'a    b')" "clean: spaces collapse"
}

test_music_default_pattern() {
    MUSIC_PATTERN="{albumartist}/{album}/{track} - {title}"
    _tags "artist=Blur" "album=Parklife" "title=Girls & Boys" "track=2"
    assert_equals "Blur/Parklife/02 - Girls & Boys.mp3" "$(_music_dest_relpath mp3 Blur false)" "path: default pattern"
}

test_music_missing_track_drops_the_dash() {
    MUSIC_PATTERN="{albumartist}/{album}/{track} - {title}"
    _tags "artist=Blur" "album=Parklife" "title=Intro"
    assert_equals "Blur/Parklife/Intro.mp3" "$(_music_dest_relpath mp3 Blur false)" "path: no track number"
}

test_music_multidisc_prefixes_the_disc() {
    MUSIC_PATTERN="{albumartist}/{album}/{track} - {title}"
    _tags "artist=Z" "album=Big" "title=Two" "track=1" "disc=2"
    assert_equals "Z/Big/2-01 - Two.flac" "$(_music_dest_relpath flac Z true)" "path: disc-track"
}

test_music_missing_names_get_fallbacks() {
    MUSIC_PATTERN="{albumartist}/{album}/{track} - {title}"
    MUSIC_FILE_STEM="my song"
    _tags "title=Only A Title"
    assert_equals "Unknown Artist/Unknown Album/Only A Title.mp3" "$(_music_dest_relpath mp3 '' false)" "path: unknown artist and album"
}

test_music_custom_pattern_with_year_and_artist() {
    MUSIC_PATTERN="{artist}/{year} - {album}/{title}"
    _tags "artist=Blur" "album=Parklife" "title=Tracy Jacks" "date=1994"
    assert_equals "Blur/1994 - Parklife/Tracy Jacks.mp3" "$(_music_dest_relpath mp3 Various false)" "path: custom pattern"
}

test_music_suspect_detects_misdecoded_text() {
    _music_suspect $'\xc3\xbf\xe5\x8f\xbe'      && assert_equals "1" "1" "suspect: UTF-16 BOM read as Latin-1" || assert_equals "suspect" "ok" "suspect: UTF-16 BOM read as Latin-1"
    _music_suspect $'abc\xef\xbf\xbddef'        && assert_equals "1" "1" "suspect: replacement character" || assert_equals "suspect" "ok" "suspect: replacement character"
    _music_suspect "Björk"                      && assert_equals "ok" "suspect" "suspect: normal accents are fine" || assert_equals "1" "1" "suspect: normal accents are fine"
    _music_suspect "東京事変"                   && assert_equals "ok" "suspect" "suspect: real CJK is fine" || assert_equals "1" "1" "suspect: real CJK is fine"
}

test_music_clean_name_matches_its_subshell_free_twin() {
    _music_clean 'AC/DC: Live?'
    assert_equals "$(_music_clean_name 'AC/DC: Live?')" "$MUSIC_CLEAN" "clean: variable and printed forms agree"
}
