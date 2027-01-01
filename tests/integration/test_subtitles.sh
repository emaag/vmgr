#!/usr/bin/env bash
# Integration tests for subtitle generation: lib/subtitles.sh
#   generate_subtitles_in_directory, edit_subtitle_interactive

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh"
load_vmgr_core
load_module_under_test "utils.sh"
load_module_under_test "subtitles.sh"

# ── Per-test setup / teardown ─────────────────────────────────────────────────

_setup() {
    TEST_TMPDIR="$(mktemp -d)"
    # Predictable, minimal defaults for all subtitle tests
    SUBTITLE_PARALLEL_JOBS=1
    SUBTITLE_SKIP_EXISTING=true
    SUBTITLE_RECURSIVE=false
    SUBTITLE_MIN_SIZE_MB=0
    SUBTITLE_MAX_SIZE_MB=0
    SUBTITLE_MODIFIED_DAYS=0
    SUBTITLE_MAX_FILES=0
    SUBTITLE_USE_GPU=false
    SUBTITLE_SHOW_DIR_STATS=false
    SUBTITLE_INTERACTIVE_EDIT=false
    SUBTITLE_AUTO_PUNCTUATION=false
    # Tests drive the mock "whisper"; the stub videos are empty files, so skip ffmpeg
    SUBTITLE_BACKEND=whisper
    SUBTITLE_EXTRACT_AUDIO=false
    SUBTITLE_TIDY_TIMING=false
    # Reset relevant stats for isolation
    STATS[subtitles_generated]=0
    STATS[subtitles_failed]=0
    STATS[files_skipped]=0
    STATS[files_processed]=0
}

_teardown() {
    [[ -n "$TEST_TMPDIR" && -d "$TEST_TMPDIR" ]] && rm -rf "$TEST_TMPDIR"
}

# ── Mock whisper helpers ──────────────────────────────────────────────────────

# Install a standard mock whisper into $TEST_TMPDIR/mock_bin and prepend to PATH.
# The mock creates a stub subtitle file and exits 0.
_setup_mock_whisper() {
    mkdir -p "$TEST_TMPDIR/mock_bin"
    cat > "$TEST_TMPDIR/mock_bin/whisper" << 'MOCKEOF'
#!/usr/bin/env bash
input_file=""; output_dir="."; format="srt"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --output_dir)     output_dir="$2"; shift 2 ;;
        --output_format)  format="$2";     shift 2 ;;
        --*) [[ -n "${MOCK_WHISPER_ARGS:-}" ]] && echo "$1 $2" >> "$MOCK_WHISPER_ARGS"; shift 2 ;;
        *) input_file="$1"; shift ;;
    esac
done
base="$(basename "${input_file%.*}")"
[[ -n "${MOCK_WHISPER_FAIL:-}" && "$input_file" == *"$MOCK_WHISPER_FAIL"* ]] && exit 3
[[ -n "${MOCK_WHISPER_CALLS:-}" ]] && echo "$input_file" >> "$MOCK_WHISPER_CALLS"
if [[ -n "${MOCK_WHISPER_SLEEP:-}" ]]; then
    printf "1\n00:00:00,000 --> 00:00:02,000\npartial\n" > "${output_dir}/${base}.${format}"
    sleep "$MOCK_WHISPER_SLEEP"
fi
if [[ -n "${MOCK_WHISPER_BODY:-}" ]]; then
    printf '%b' "$MOCK_WHISPER_BODY" > "${output_dir}/${base}.${format}"
else
    printf "1\n00:00:00,000 --> 00:00:02,000\nMock subtitle\n" > "${output_dir}/${base}.${format}"
fi
exit 0
MOCKEOF
    chmod +x "$TEST_TMPDIR/mock_bin/whisper"
    _SAVED_PATH="$PATH"
    export PATH="$TEST_TMPDIR/mock_bin:$PATH"
}

_restore_path() {
    export PATH="$_SAVED_PATH"
}

# ── Tests: backend, validity, cleanup, new options ───────────────────────────

test_subtitles_get_whisper_command_backend() {
    _setup
    mkdir -p "$TEST_TMPDIR/bin2"
    printf '#!/bin/sh\n' > "$TEST_TMPDIR/bin2/whisper-ctranslate2"
    printf '#!/bin/sh\n' > "$TEST_TMPDIR/bin2/whisper"
    chmod +x "$TEST_TMPDIR/bin2/"*
    local saved="$PATH"; export PATH="$TEST_TMPDIR/bin2:$PATH"
    SUBTITLE_BACKEND=auto;    assert_equals "whisper-ctranslate2" "$(get_whisper_command)" "backend auto: prefers faster-whisper"
    SUBTITLE_BACKEND=whisper; assert_equals "whisper" "$(get_whisper_command)" "backend whisper: forces openai-whisper"
    SUBTITLE_BACKEND=faster;  assert_equals "whisper-ctranslate2" "$(get_whisper_command)" "backend faster: forces faster-whisper"
    export PATH="$saved"
    _teardown
}

test_subtitles_valid_vtt_and_srt() {
    _setup
    printf 'WEBVTT\n\n00:01.000 --> 00:02.000\nhi\n' > "$TEST_TMPDIR/a.vtt"
    printf '1\n00:00:01,000 --> 00:00:02,000\nhi\n' > "$TEST_TMPDIR/a.srt"
    : > "$TEST_TMPDIR/empty.vtt"
    _is_valid_subtitle "$TEST_TMPDIR/a.vtt" vtt; assert_equals "0" "$?" "valid vtt is accepted"
    _is_valid_subtitle "$TEST_TMPDIR/a.srt" srt; assert_equals "0" "$?" "valid srt is accepted"
    _is_valid_subtitle "$TEST_TMPDIR/a.vtt" srt; assert_equals "1" "$?" "vtt is not a valid srt"
    _is_valid_subtitle "$TEST_TMPDIR/empty.vtt" vtt; assert_equals "1" "$?" "empty vtt is rejected"
    _teardown
}

test_subtitles_fix_punctuation_only_touches_text() {
    _setup
    printf '1\n00:00:01,000 --> 00:00:02,000\nwell i think i can\n' > "$TEST_TMPDIR/p.srt"
    fix_punctuation "$TEST_TMPDIR/p.srt" >/dev/null 2>&1
    local out; out="$(cat "$TEST_TMPDIR/p.srt")"
    assert_contains "Well I think I can" "$out" "punctuation: text fixed"
    assert_contains "00:00:01,000 --> 00:00:02,000" "$out" "punctuation: timestamps untouched"
    _teardown
}

test_subtitles_fix_punctuation_keeps_wrapped_lines_lowercase() {
    _setup
    printf '1\n00:00:01,000 --> 00:00:02,000\ntake a seat and make\nyourself comfortable.\n\n2\n00:00:03,000 --> 00:00:04,000\nthanks, but\n\n3\n00:00:05,000 --> 00:00:06,000\nnot now...\n\n4\n00:00:07,000 --> 00:00:08,000\nmaybe later\n' > "$TEST_TMPDIR/p.srt"
    fix_punctuation "$TEST_TMPDIR/p.srt" >/dev/null 2>&1
    local out; out="$(grep '^[A-Za-z]' "$TEST_TMPDIR/p.srt" | tr '\n' '|')"
    assert_equals "Take a seat and make|yourself comfortable.|Thanks, but|not now...|maybe later|" "$out" \
        "punctuation: only sentence starts are capitalised"
    _teardown
}

test_subtitles_threads_use_real_cores() {
    _setup
    mkdir -p "$TEST_TMPDIR/cpu"
    printf '#!/bin/sh\nprintf "# CORE,SOCKET\\n0,0\\n0,0\\n1,0\\n1,0\\n2,0\\n2,0\\n3,0\\n3,0\\n"\n' > "$TEST_TMPDIR/cpu/lscpu"
    chmod +x "$TEST_TMPDIR/cpu/lscpu"
    local saved="$PATH"; export PATH="$TEST_TMPDIR/cpu:$PATH"
    assert_equals "4" "$(_subtitle_threads)" "threads: real cores, not hyper-threads"
    assert_equals "2" "$(SUBTITLE_PARALLEL_JOBS=2 _subtitle_threads)" "threads: shared between parallel jobs"
    assert_equals "1" "$(SUBTITLE_PARALLEL_JOBS=8 _subtitle_threads)" "threads: at least one"
    assert_equals "6" "$(SUBTITLE_THREADS=6 _subtitle_threads)" "threads: override wins"
    export PATH="$saved"
    _teardown
}

test_subtitles_auto_model() {
    _setup
    mkdir -p "$TEST_TMPDIR/probe"
    printf '#!/bin/sh\necho "${MOCK_DURATION}"\n' > "$TEST_TMPDIR/probe/ffprobe"
    chmod +x "$TEST_TMPDIR/probe/ffprobe"
    local saved="$PATH"; export PATH="$TEST_TMPDIR/probe:$PATH"
    assert_equals "small" "$(MOCK_DURATION=300.5 _auto_model_for v.mp4)" "auto model: small for a short video"
    assert_equals "base" "$(MOCK_DURATION=9000 _auto_model_for v.mp4)" "auto model: base over 2 hours"
    assert_equals "small" "$(MOCK_DURATION=N/A _auto_model_for v.mp4)" "auto model: small when the length is unknown"
    export PATH="$saved"
    _teardown
}

test_subtitles_coverage_goes_to_the_card_for_one_video() {
    _setup; _setup_mock_whisper
    mkdir -p "$TEST_TMPDIR/v"; touch "$TEST_TMPDIR/v/a.mp4"
    printf '#!/bin/sh\necho 1290\n' > "$TEST_TMPDIR/mock_bin/ffprobe"; chmod +x "$TEST_TMPDIR/mock_bin/ffprobe"
    SUBTITLE_CARD_COVERAGE=""
    SUBTITLE_CARD_FOLLOWS=true generate_subtitles_in_directory "$TEST_TMPDIR/v" base srt en false >/dev/null 2>&1
    assert_contains "1 cue, 0:00 to 0:02 of 21:30" "$SUBTITLE_CARD_COVERAGE" "card: one video hands its coverage over"
    touch "$TEST_TMPDIR/v/b.mp4" "$TEST_TMPDIR/v/c.mp4"; rm -f "$TEST_TMPDIR/v/a.srt"
    SUBTITLE_CARD_COVERAGE=""
    SUBTITLE_CARD_FOLLOWS=true generate_subtitles_in_directory "$TEST_TMPDIR/v" base srt en false >/dev/null 2>&1
    assert_equals "" "$SUBTITLE_CARD_COVERAGE" "card: several videos keep it per video"
    _restore_path; _teardown
}

_cue_text() { grep -vE '^[0-9]+$|-->|^$' "$1" | tr '\n' ' '; }

test_subtitles_scraps_are_joined() {
    _setup
    command -v perl >/dev/null || { assert_equals "1" "1" "scraps skipped (no perl)"; _teardown; return; }
    local f="$TEST_TMPDIR/s.srt" before
    printf '1\n00:00:12,180 --> 00:00:18,180\nA student informed me that they got into\nan argument in front of the class, which\n\n2\n00:00:18,220 --> 00:00:18,340\nis\n\n3\n00:00:18,380 --> 00:00:20,940\nabsolutely unacceptable at my school.\n\n4\n00:00:25,000 --> 00:00:25,200\nYes.\n' > "$f"
    before="$(_cue_text "$f")"
    _join_subtitle_scraps "$f" srt
    assert_equals "$before" "$(_cue_text "$f")" "scraps: no word is lost or moved"
    assert_contains $'in front of the class,\n\n2\n' "$(cat "$f")" "scraps: divided at the comma"
    assert_contains $'--> 00:00:20,940\nwhich is absolutely unacceptable at my\nschool.' "$(cat "$f")" "scraps: the lone word joins its sentence"
    assert_contains $'3\n00:00:25,000 --> 00:00:25,200\nYes.' "$(cat "$f")" "scraps: a cue after a pause stays on its own"
    printf '1\n00:00:01,000 --> 00:00:06,000\nWe are going to ask for some help from Dr.\n\n2\n00:00:06,040 --> 00:00:09,000\nAllen about the files on the desk today.\n' > "$f"
    _join_subtitle_scraps "$f" srt
    assert_not_contains $'Dr.\n\n' "$(cat "$f")" "scraps: a title is not the end of a sentence"
    _teardown
}

test_subtitles_scraps_leave_the_rest_alone() {
    _setup
    command -v perl >/dev/null || { assert_equals "1" "1" "scraps skipped (no perl)"; _teardown; return; }
    local f="$TEST_TMPDIR/s.srt" name body
    while IFS='|' read -r name body; do
        printf '%b' "$body" > "$f"; cp "$f" "$f.before"
        _join_subtitle_scraps "$f" srt
        assert_equals "$(cat "$f.before")" "$(cat "$f")" "scraps: $name"
    done <<'CASES'
whole sentences are not touched|1\n00:00:01,000 --> 00:00:03,000\nOne sentence here.\n\n2\n00:00:03,040 --> 00:00:05,000\nAnother one.\n\n
speaker labels are not touched|1\n00:00:01,000 --> 00:00:03,000\n[SPEAKER_00]: and then\n\n2\n00:00:03,040 --> 00:00:03,200\n[SPEAKER_01]: no\n\n
languages without spaces are not touched|1\n00:00:01,000 --> 00:00:03,000\n今日は\n\n2\n00:00:03,040 --> 00:00:03,200\n天気\n\n
a file it cannot read is not touched|1\nnot a time\nhello\n\n
CASES
    printf '1\n00:00:01,000 --> 00:00:03,000\nJe suis allé à la\n\n2\n00:00:03,040 --> 00:00:03,200\nforêt\n' > "$f"
    _join_subtitle_scraps "$f" srt
    assert_contains "Je suis allé à la forêt" "$(cat "$f")" "scraps: accents survive"
    _teardown
}

test_subtitles_hint_is_a_sentence() {
    assert_equals "$(_subtitle_hint "Grafana, breed")" "$(_subtitle_hint "  Grafana, breed, ")" "hint: spaces and a last comma are dropped"
    assert_contains "." "$(_subtitle_hint "Grafana")" "hint: a word list ends like a sentence"
    assert_equals "Is it Grafana?" "$(_subtitle_hint "Is it Grafana?")" "hint: a sentence stays as typed"
    assert_equals "" "$(_subtitle_hint "   ")" "hint: nothing stays nothing"
}

# Mock whisper-ctranslate2 that writes an SRT (and JSON for "all"). $1: --help text
_setup_mock_faster() {
    mkdir -p "$TEST_TMPDIR/mock_bin" "$TEST_TMPDIR/v"
    cat > "$TEST_TMPDIR/mock_bin/whisper-ctranslate2" <<MOCK
#!/usr/bin/env bash
[[ "\$1" == --help ]] && { echo "$1"; exit 0; }
while [[ \$# -gt 0 ]]; do case "\$1" in
    --output_dir) d="\$2"; shift 2 ;;
    --output_format) o="\$2"; shift 2 ;;
    --*) echo "\$1 \$2" >> "\$MOCK_WHISPER_ARGS"; shift 2 ;;
    *) f="\$1"; shift ;;
esac; done
b="\$d/\$(basename "\${f%.*}")"
printf '1\n00:00:02,000 --> 00:00:31,000\nDo you want to go?\n' > "\$b.srt"
[[ "\$o" == all ]] && { touch "\$b.vtt" "\$b.tsv" "\$b.txt"; echo '{"segments":[{"words":[{"start":2,"end":2.2,"word":" Do"},{"start":29,"end":29.5,"word":" you"},{"start":29.5,"end":30,"word":" want"},{"start":30,"end":30.5,"word":" to"},{"start":30.5,"end":31,"word":" go?"}]}]}' > "\$b.json"; }
exit 0
MOCK
    printf '#!/bin/sh\nfor a; do :; done\necho sound > "$a"\n' > "$TEST_TMPDIR/mock_bin/ffmpeg"
    chmod +x "$TEST_TMPDIR/mock_bin/"*
    _ORIG_PATH="$PATH"; export PATH="$TEST_TMPDIR/mock_bin:$PATH"
    SUBTITLE_BACKEND=faster
    touch "$TEST_TMPDIR/v/x.mp4"
}

test_subtitles_hint_reaches_the_whole_video() {
    _setup; _setup_mock_faster "--hotwords HOTWORDS"
    SUBTITLE_INITIAL_PROMPT="Grafana, Kubernetes"
    MOCK_WHISPER_ARGS="$TEST_TMPDIR/args" generate_subtitles_in_directory "$TEST_TMPDIR/v" base srt en false >/dev/null 2>&1
    assert_contains "--hotwords Grafana, Kubernetes." "$(cat "$TEST_TMPDIR/args")" "hint: given as hotwords"
    assert_not_contains "--initial_prompt" "$(cat "$TEST_TMPDIR/args")" "hint: not given twice"
    export PATH="$_ORIG_PATH"
    _setup_mock_faster "an older version"; rm -f "$TEST_TMPDIR/v/x.srt" "$TEST_TMPDIR/args"
    MOCK_WHISPER_ARGS="$TEST_TMPDIR/args" generate_subtitles_in_directory "$TEST_TMPDIR/v" base srt en false >/dev/null 2>&1
    assert_contains "--initial_prompt Grafana, Kubernetes." "$(cat "$TEST_TMPDIR/args")" "hint: older versions get the initial prompt"
    SUBTITLE_INITIAL_PROMPT=""
    export PATH="$_ORIG_PATH"; _teardown
}

test_subtitles_sensitive() {
    _setup; _setup_mock_faster ""
    MOCK_WHISPER_ARGS="$TEST_TMPDIR/args" generate_subtitles_in_directory "$TEST_TMPDIR/v" base srt en false >/dev/null 2>&1
    assert_not_contains "--vad_threshold" "$(cat "$TEST_TMPDIR/args")" "sensitive: off by default"
    rm -f "$TEST_TMPDIR/v/x.srt"
    SUBTITLE_SENSITIVE=true
    MOCK_WHISPER_ARGS="$TEST_TMPDIR/args" generate_subtitles_in_directory "$TEST_TMPDIR/v" base srt en false >/dev/null 2>&1
    SUBTITLE_SENSITIVE=false
    assert_contains "--vad_threshold 0.2" "$(cat "$TEST_TMPDIR/args")" "sensitive: the detector accepts softer speech"
    export PATH="$_ORIG_PATH"; _teardown
}

test_subtitles_word_times_correct_the_cues() {
    _setup; _setup_mock_faster ""
    perl -MJSON::PP -e1 2>/dev/null || { assert_equals "1" "1" "word times skipped (no perl JSON)"; export PATH="$_ORIG_PATH"; _teardown; return; }
    SUBTITLE_EXTRACT_AUDIO=true; SUBTITLE_TIDY_TIMING=true
    MOCK_WHISPER_ARGS="$TEST_TMPDIR/args" generate_subtitles_in_directory "$TEST_TMPDIR/v" base srt en false >/dev/null 2>&1
    assert_contains "00:00:28,750 --> 00:00:31,000" "$(cat "$TEST_TMPDIR/v/x.srt")" "word times: the line starts when it is spoken"
    assert_equals "x.mp4 x.srt" "$(ls "$TEST_TMPDIR/v" | tr '\n' ' ' | sed 's/ $//')" "word times: no other files are left by the video"
    rm -f "$TEST_TMPDIR/v/x.srt"; SUBTITLE_TIDY_TIMING=false
    MOCK_WHISPER_ARGS="$TEST_TMPDIR/args" generate_subtitles_in_directory "$TEST_TMPDIR/v" base srt en false >/dev/null 2>&1
    assert_contains "00:00:02,000 --> 00:00:31,000" "$(cat "$TEST_TMPDIR/v/x.srt")" "word times: --no-tidy keeps Whisper's times"
    SUBTITLE_EXTRACT_AUDIO=false
    export PATH="$_ORIG_PATH"; _teardown
}

test_subtitles_retime_cues() {
    _setup
    perl -MJSON::PP -e1 2>/dev/null || { assert_equals "1" "1" "retime skipped (no perl JSON)"; _teardown; return; }
    local f="$TEST_TMPDIR/r.srt" j="$TEST_TMPDIR/r.json"
    printf '1\n00:00:01,000 --> 00:00:21,000\nCafé is open. Come in now, my friend.\n\n' > "$f"
    echo '{"segments":[{"words":[{"start":1,"end":1.5,"word":" Café"},{"start":1.5,"end":1.7,"word":" is"},{"start":1.7,"end":2,"word":" open."},{"start":2,"end":2.2,"word":" Come"},{"start":19,"end":19.5,"word":" in"},{"start":19.5,"end":20,"word":" now,"},{"start":20,"end":20.5,"word":" my"},{"start":20.5,"end":21,"word":" friend."}]}]}' > "$j"
    _retime_subtitle_cues "$f" "$j"
    assert_equals $'1\n00:00:01,000 --> 00:00:02,000\nCafé is open.\n\n2\n00:00:18,750 --> 00:00:21,000\nCome in now, my friend.' "$(cat "$f")" "retime: divided at the silence, the first word goes with its sentence"
    printf '1\n00:00:01,000 --> 00:00:21,000\nOther words.\n\n' > "$f"; cp "$f" "$f.before"
    _retime_subtitle_cues "$f" "$j"
    assert_equals "$(cat "$f.before")" "$(cat "$f")" "retime: text that does not match is left alone"
    echo 'not json' > "$j"; _retime_subtitle_cues "$f" "$j"
    assert_equals "$(cat "$f.before")" "$(cat "$f")" "retime: damaged word times are ignored"
    _teardown
}

test_subtitles_repeats_are_merged() {
    _setup
    command -v perl >/dev/null || { assert_equals "1" "1" "repeats skipped (no perl)"; _teardown; return; }
    local f="$TEST_TMPDIR/e.srt"
    printf '1\n00:00:01,000 --> 00:00:02,700\nI am going to the store.\n\n2\n00:00:02,740 --> 00:00:03,200\nI am going to the store.\n\n3\n00:00:03,240 --> 00:00:03,800\nYeah.\n\n4\n00:00:03,840 --> 00:00:04,100\nI am going to the store.\n\n' > "$f"
    _merge_subtitle_repeats "$f" srt
    assert_equals $'1\n00:00:01,000 --> 00:00:03,200\nI am going to the store.\n\n2\n00:00:03,240 --> 00:00:03,800\nYeah.' "$(cat "$f")" "repeats: flashes of the same line are merged"
    printf '1\n00:00:01,000 --> 00:00:02,000\nNo.\n\n2\n00:00:02,040 --> 00:00:03,000\nNo.\n\n3\n00:00:05,000 --> 00:00:05,300\nNo.\n\n' > "$f"; cp "$f" "$f.before"
    _merge_subtitle_repeats "$f" srt
    assert_equals "$(cat "$f.before")" "$(cat "$f")" "repeats: lines said twice at a normal pace stay"
    _teardown
}

test_subtitles_turbo_does_not_translate() {
    _setup; _setup_mock_whisper
    mkdir -p "$TEST_TMPDIR/v"; touch "$TEST_TMPDIR/v/movie.mp4"
    SUBTITLE_TRANSLATE=true
    MOCK_WHISPER_ARGS="$TEST_TMPDIR/args" generate_subtitles_in_directory "$TEST_TMPDIR/v" turbo srt auto false >/dev/null 2>&1
    SUBTITLE_TRANSLATE=false
    assert_contains "--model medium" "$(cat "$TEST_TMPDIR/args")" "turbo: medium is used for translation"
    _restore_path; _teardown
}

test_subtitles_coverage() {
    _setup
    mkdir -p "$TEST_TMPDIR/probe"
    printf '#!/bin/sh\necho "${MOCK_DURATION}"\n' > "$TEST_TMPDIR/probe/ffprobe"
    chmod +x "$TEST_TMPDIR/probe/ffprobe"
    local saved="$PATH"; export PATH="$TEST_TMPDIR/probe:$PATH"
    printf '1\n00:00:02,560 --> 00:00:04,480\na\n\n2\n00:00:14,860 --> 00:00:15,860\nb\n' > "$TEST_TMPDIR/a.srt"
    printf 'WEBVTT\n\n00:01.000 --> 00:02.000\na\n\n01:00:00.000 --> 01:00:05.000\nb\n' > "$TEST_TMPDIR/a.vtt"
    assert_equals $'2 cues, 0:02 to 0:15 of 21:30\nNo talking found in 0:15 to 21:30' \
        "$(MOCK_DURATION=1290.0 _subtitle_coverage "$TEST_TMPDIR/a.srt" srt v.mp4)" "coverage: long tail without speech is named"
    assert_equals "2 cues, 0:02 to 0:15 of 0:20" \
        "$(MOCK_DURATION=20.5 _subtitle_coverage "$TEST_TMPDIR/a.srt" srt v.mp4)" "coverage: short video has no gap line"
    assert_equals $'2 cues, 0:01 to 1:00:05 of 1:00:10\nNo talking found in 0:02 to 1:00:00' \
        "$(MOCK_DURATION=3610 _subtitle_coverage "$TEST_TMPDIR/a.vtt" vtt v.mp4)" "coverage: vtt, gap in the middle"
    assert_equals "" "$(MOCK_DURATION=N/A _subtitle_coverage "$TEST_TMPDIR/a.srt" srt v.mp4)" "coverage: silent when the length is unknown"
    export PATH="$saved"
    _teardown
}

test_subtitles_tidy_timing() {
    _setup
    command -v perl >/dev/null || { assert_equals "1" "1" "tidy timing skipped (no perl)"; _teardown; return; }
    printf '1\n00:00:01,000 --> 00:00:01,200\nshort\n\n2\n00:00:05,000 --> 00:00:07,000\nlong\n\n3\n00:00:06,500 --> 00:00:08,000\noverlap\n' > "$TEST_TMPDIR/t.srt"
    _tidy_subtitle_timing "$TEST_TMPDIR/t.srt" srt
    local out; out="$(cat "$TEST_TMPDIR/t.srt")"
    assert_contains "00:00:01,000 --> 00:00:02,000" "$out" "tidy: short cue stretched to 1 s"
    assert_contains "00:00:05,000 --> 00:00:06,460" "$out" "tidy: overlap trimmed"
    assert_contains "00:00:06,500 --> 00:00:08,000" "$out" "tidy: later cue unchanged"
    printf '1\n00:00:51,060 --> 00:14:38,450\nTake it slow and easy now\n' > "$TEST_TMPDIR/long.srt"
    _tidy_subtitle_timing "$TEST_TMPDIR/long.srt" srt
    assert_contains "00:00:51,060 --> 00:01:01,060" "$(cat "$TEST_TMPDIR/long.srt")" "tidy: runaway cue with some text cut to 10 s"
    printf '1\n00:00:01,000 --> 00:00:03,000\nReal line here today\n\n2\n00:00:07,390 --> 00:15:09,640\nPlease.\n\n3\n00:15:10,000 --> 00:15:12,000\nNext real line one two\n' > "$TEST_TMPDIR/drop.srt"
    _tidy_subtitle_timing "$TEST_TMPDIR/drop.srt" srt
    local d; d="$(cat "$TEST_TMPDIR/drop.srt")"
    assert_not_contains "Please." "$d" "tidy: near-empty runaway cue dropped"
    assert_contains "2
00:15:10,000 --> 00:15:12,000" "$d" "tidy: cues renumbered after a drop"
    SUBTITLE_DROP_RUNAWAY=false
    printf '1\n00:00:07,390 --> 00:15:09,640\nPlease.\n' > "$TEST_TMPDIR/keep.srt"
    _tidy_subtitle_timing "$TEST_TMPDIR/keep.srt" srt
    SUBTITLE_DROP_RUNAWAY=true
    assert_contains "00:00:07,390 --> 00:00:17,390" "$(cat "$TEST_TMPDIR/keep.srt")" "tidy: SUBTITLE_DROP_RUNAWAY=false keeps and caps it"
    _teardown
}

test_subtitles_large_maps_to_large_v3_for_faster_backend() {
    _setup
    mkdir -p "$TEST_TMPDIR/mock_bin" "$TEST_TMPDIR/v"
    printf '#!/usr/bin/env bash\nwhile [ $# -gt 0 ]; do case "$1" in --model) echo "$2" >> "$MOCK_WHISPER_ARGS"; shift 2;; --output_dir) d="$2"; shift 2;; --*) shift 2;; *) f="$1"; shift;; esac; done\nb="$(basename "${f%%.*}")"\nprintf "1\\n00:00:00,000 --> 00:00:02,000\\nhi\\n" > "$d/$b.srt"\n' > "$TEST_TMPDIR/mock_bin/whisper-ctranslate2"
    chmod +x "$TEST_TMPDIR/mock_bin/whisper-ctranslate2"
    touch "$TEST_TMPDIR/v/x.mp4"
    local saved="$PATH"; export PATH="$TEST_TMPDIR/mock_bin:$PATH"
    SUBTITLE_BACKEND=faster
    MOCK_WHISPER_ARGS="$TEST_TMPDIR/args" generate_subtitles_in_directory "$TEST_TMPDIR/v" large srt auto false >/dev/null 2>&1
    export PATH="$saved"
    assert_equals "large-v3" "$(head -n1 "$TEST_TMPDIR/args" 2>/dev/null)" "large: passed as large-v3 to whisper-ctranslate2"
    _teardown
}

test_subtitles_lang_tag_names_and_skips() {
    _setup; _setup_mock_whisper
    mkdir -p "$TEST_TMPDIR/v"; touch "$TEST_TMPDIR/v/movie.mp4"
    SUBTITLE_LANG_TAG=true
    generate_subtitles_in_directory "$TEST_TMPDIR/v" base srt en false >/dev/null 2>&1
    assert_file_exists "$TEST_TMPDIR/v/movie.en.srt" "lang tag: movie.en.srt created"
    assert_file_not_exists "$TEST_TMPDIR/v/movie.srt" "lang tag: untagged file moved away"
    MOCK_WHISPER_CALLS="$TEST_TMPDIR/calls" generate_subtitles_in_directory "$TEST_TMPDIR/v" base srt en false >/dev/null 2>&1
    assert_file_not_exists "$TEST_TMPDIR/calls" "lang tag: second run skips the tagged subtitle"
    SUBTITLE_LANG_TAG=false
    _restore_path; _teardown
}

test_subtitles_options_reach_whisper() {
    _setup; _setup_mock_whisper
    mkdir -p "$TEST_TMPDIR/v"; touch "$TEST_TMPDIR/v/movie.mp4"
    SUBTITLE_INITIAL_PROMPT="Grafana"; SUBTITLE_TRANSLATE=true
    MOCK_WHISPER_ARGS="$TEST_TMPDIR/args" generate_subtitles_in_directory "$TEST_TMPDIR/v" base srt auto false >/dev/null 2>&1
    local a; a="$(cat "$TEST_TMPDIR/args")"
    assert_contains "--initial_prompt Grafana" "$a" "options: initial prompt passed"
    assert_contains "--task translate" "$a" "options: translate passed"
    assert_contains "--condition_on_previous_text False" "$a" "options: anti-hallucination flag passed"
    assert_contains "--max_line_width 42" "$a" "options: line width passed"
    SUBTITLE_INITIAL_PROMPT=""; SUBTITLE_TRANSLATE=false
    _restore_path; _teardown
}

test_subtitles_progress_parse() {
    _setup
    printf '\r  0%%|  | 0/1749.67 [00:00<?, ?seconds/s]\r  3%%|███| 51.4/1749.67 [01:21<44:47,  1.58s/seconds]' > "$TEST_TMPDIR/log"
    assert_equals "3 01:21 44:47" "$(_whisper_progress_parse "$TEST_TMPDIR/log")" "progress: newest frame parsed"
    printf 'only a warning line\n' > "$TEST_TMPDIR/log2"
    _whisper_progress_parse "$TEST_TMPDIR/log2" >/dev/null; assert_equals "1" "$?" "progress: no frame yet returns 1"
    printf '100%%|██| 1234/1234 [00:10<00:00, 120frames/s]' > "$TEST_TMPDIR/log3"
    assert_equals "100 00:10 00:00" "$(_whisper_progress_parse "$TEST_TMPDIR/log3")" "progress: openai-whisper frames parsed"
    _teardown
}

# ── Tests: generate_subtitles_in_directory ────────────────────────────────────

test_subtitles_nonexistent_dir_returns_error() {
    _setup
    local rc=0
    generate_subtitles_in_directory "/nonexistent/dir/xyz_vmgr_test" >/dev/null 2>&1 || rc=$?
    assert_equals "1" "$rc" "nonexistent dir: returns 1"
    _teardown
}

test_subtitles_no_whisper_not_installed() {
    _setup
    local dir="$TEST_TMPDIR/videos"
    mkdir -p "$dir"
    touch "$dir/video.mp4"
    # Use an empty bin directory so neither whisper nor whisper.cpp is found
    mkdir -p "$TEST_TMPDIR/empty_bin"
    local saved_path="$PATH"
    export PATH="$TEST_TMPDIR/empty_bin"
    local rc=0
    generate_subtitles_in_directory "$dir" >/dev/null 2>&1 || rc=$?
    export PATH="$saved_path"
    assert_equals "1" "$rc" "no whisper: returns 1 when whisper not installed"
    _teardown
}

test_subtitles_empty_dir_exits_zero() {
    _setup
    _setup_mock_whisper
    local dir="$TEST_TMPDIR/empty"
    mkdir -p "$dir"
    local rc=0
    generate_subtitles_in_directory "$dir" >/dev/null 2>&1 || rc=$?
    _restore_path
    assert_equals "0" "$rc" "empty dir: exits 0 when no video files found"
    _teardown
}

test_subtitles_creates_srt_file() {
    _setup
    _setup_mock_whisper
    touch "$TEST_TMPDIR/movie.mp4"
    generate_subtitles_in_directory "$TEST_TMPDIR" "base" "srt" "auto" false >/dev/null 2>&1
    _restore_path
    assert_file_exists "$TEST_TMPDIR/movie.srt" "creates srt: .srt file created for .mp4"
    _teardown
}

test_subtitles_updates_stats_generated() {
    _setup
    _setup_mock_whisper
    touch "$TEST_TMPDIR/movie.mp4"
    generate_subtitles_in_directory "$TEST_TMPDIR" >/dev/null 2>&1
    _restore_path
    assert_not_equals "0" "${STATS[subtitles_generated]}" \
        "stats: subtitles_generated incremented after generation"
    _teardown
}

test_subtitles_skip_existing() {
    _setup
    _setup_mock_whisper
    touch "$TEST_TMPDIR/movie.mp4"
    # Must look like a valid SRT (has a timestamp line) or _is_valid_subtitle
    # treats it as an incomplete leftover and reprocesses it regardless of
    # SUBTITLE_SKIP_EXISTING.
    printf "1\n00:00:00,000 --> 00:00:02,000\nORIGINAL\n" > "$TEST_TMPDIR/movie.srt"
    SUBTITLE_SKIP_EXISTING=true
    generate_subtitles_in_directory "$TEST_TMPDIR" >/dev/null 2>&1
    _restore_path
    local content
    content=$(cat "$TEST_TMPDIR/movie.srt")
    assert_contains "ORIGINAL" "$content" "skip existing: .srt content unchanged"
    assert_not_equals "0" "${STATS[files_skipped]}" \
        "skip existing: files_skipped stat incremented"
    _teardown
}

test_subtitles_no_skip_when_flag_off() {
    _setup
    _setup_mock_whisper
    touch "$TEST_TMPDIR/movie.mp4"
    echo "ORIGINAL" > "$TEST_TMPDIR/movie.srt"
    SUBTITLE_SKIP_EXISTING=false
    generate_subtitles_in_directory "$TEST_TMPDIR" >/dev/null 2>&1
    _restore_path
    local content
    content=$(cat "$TEST_TMPDIR/movie.srt")
    assert_contains "Mock subtitle" "$content" \
        "no skip flag off: .srt overwritten by mock whisper"
    _teardown
}

test_subtitles_dry_run_no_file_created() {
    _setup
    _setup_mock_whisper
    touch "$TEST_TMPDIR/movie.mp4"
    local rc=0
    generate_subtitles_in_directory "$TEST_TMPDIR" "base" "srt" "auto" true >/dev/null 2>&1 || rc=$?
    _restore_path
    assert_equals "0" "$rc" "dry run: exits 0"
    assert_file_not_exists "$TEST_TMPDIR/movie.srt" "dry run: no .srt created"
    _teardown
}

test_subtitles_max_files_limits_processing() {
    _setup
    _setup_mock_whisper
    touch "$TEST_TMPDIR/alpha.mp4"
    touch "$TEST_TMPDIR/beta.mp4"
    touch "$TEST_TMPDIR/gamma.mp4"
    SUBTITLE_MAX_FILES=2
    generate_subtitles_in_directory "$TEST_TMPDIR" >/dev/null 2>&1
    _restore_path
    local -a srt_files
    mapfile -t srt_files < <(find "$TEST_TMPDIR" -maxdepth 1 -name "*.srt")
    assert_equals "2" "${#srt_files[@]}" "max files: exactly 2 .srt files created"
    _teardown
}

test_subtitles_language_auto_no_lang_arg() {
    _setup
    local args_log="$TEST_TMPDIR/whisper_args.log"
    # Build a logging mock whisper; embed $args_log path at write time
    mkdir -p "$TEST_TMPDIR/mock_bin"
    cat > "$TEST_TMPDIR/mock_bin/whisper" << MOCKEOF
#!/usr/bin/env bash
echo "\$@" >> "${args_log}"
input_file=""; output_dir="."; format="srt"
while [[ \$# -gt 0 ]]; do
    case "\$1" in
        --output_dir)    output_dir="\$2"; shift 2 ;;
        --output_format) format="\$2";     shift 2 ;;
        --model|--language|--device) shift 2 ;;
        --verbose|--fp16) shift 2 ;;
        *) input_file="\$1"; shift ;;
    esac
done
base="\$(basename "\${input_file%.*}")"
printf "1\n00:00:00,000 --> 00:00:02,000\nMock subtitle\n" > "\${output_dir}/\${base}.\${format}"
exit 0
MOCKEOF
    chmod +x "$TEST_TMPDIR/mock_bin/whisper"
    local saved_path="$PATH"
    export PATH="$TEST_TMPDIR/mock_bin:$PATH"

    touch "$TEST_TMPDIR/video.mp4"
    generate_subtitles_in_directory "$TEST_TMPDIR" "base" "srt" "auto" false >/dev/null 2>&1

    export PATH="$saved_path"

    local has_lang=false
    if [[ -f "$args_log" ]] && grep -q -- "--language" "$args_log" 2>/dev/null; then
        has_lang=true
    fi
    assert_equals "false" "$has_lang" \
        "auto language: --language not passed to whisper when language is auto"
    _teardown
}

# ── Tests: edit_subtitle_interactive ─────────────────────────────────────────

test_edit_subtitle_missing_file_returns_error() {
    _setup
    local rc=0
    edit_subtitle_interactive "/nonexistent/subtitle_vmgr_test.srt" >/dev/null 2>&1 || rc=$?
    assert_equals "1" "$rc" "edit missing file: returns 1"
    _teardown
}

test_edit_subtitle_calls_editor() {
    _setup
    touch "$TEST_TMPDIR/video.srt"
    local sentinel="$TEST_TMPDIR/editor_called"
    # Mock editor touches a sentinel file so we can verify it was invoked
    cat > "$TEST_TMPDIR/mock_editor.sh" << EDITOREOF
#!/usr/bin/env bash
touch "${sentinel}"
EDITOREOF
    chmod +x "$TEST_TMPDIR/mock_editor.sh"
    EDITOR="$TEST_TMPDIR/mock_editor.sh"
    edit_subtitle_interactive "$TEST_TMPDIR/video.srt" >/dev/null 2>&1
    assert_file_exists "$sentinel" "edit subtitle: editor was invoked"
    _teardown
}

# ── Filler cues and "no speech" ───────────────────────────────────────────────

_FILLER_SRT='1\n00:00:00,000 --> 00:00:07,000\n.\n\n2\n00:00:07,000 --> 00:00:14,000\n...\n\n3\n00:00:14,000 --> 00:00:21,000\n.\n'
_MIXED_SRT='1\n00:00:00,000 --> 00:00:02,000\nHello there\n\n2\n00:00:02,000 --> 00:00:09,000\n.\n\n3\n00:00:09,000 --> 00:00:11,000\nSecond line\nstill the same cue\n'

test_clean_cues_reports_no_speech_for_filler_only() {
    _setup
    printf '%b' "$_FILLER_SRT" > "$TEST_TMPDIR/a.srt"
    local rc=0
    _clean_subtitle_cues "$TEST_TMPDIR/a.srt" srt || rc=$?
    assert_equals "1" "$rc" "clean cues: filler only means no speech"
    assert_equals "3" "$_SUBTITLE_REMOVED_CUES" "clean cues: counts the filler cues"
    _teardown
}

test_clean_cues_drops_filler_and_renumbers() {
    _setup
    printf '%b' "$_MIXED_SRT" > "$TEST_TMPDIR/a.srt"
    _clean_subtitle_cues "$TEST_TMPDIR/a.srt" srt
    assert_equals "1" "$_SUBTITLE_REMOVED_CUES" "clean cues: one filler cue removed"
    local out; out="$(cat "$TEST_TMPDIR/a.srt")"
    assert_contains "Hello there" "$out" "clean cues: real text kept"
    assert_contains $'2\n00:00:09,000 --> 00:00:11,000\nSecond line\nstill the same cue' "$out" "clean cues: cues renumbered, multi-line cue intact"
    [[ "$out" != *"00:00:02,000 --> 00:00:09,000"* ]]
    assert_equals "0" "$?" "clean cues: the filler cue's timestamp is gone"
    _teardown
}

test_clean_cues_leaves_a_clean_file_untouched() {
    _setup
    printf '1\n00:00:00,000 --> 00:00:02,000\nHello\n\n2\n00:00:02,000 --> 00:00:04,000\nWorld\n\n' > "$TEST_TMPDIR/a.srt"
    local before; before="$(cat "$TEST_TMPDIR/a.srt")"
    _clean_subtitle_cues "$TEST_TMPDIR/a.srt" srt
    assert_equals "$before" "$(cat "$TEST_TMPDIR/a.srt")" "clean cues: a file with real text only is not rewritten"
    _teardown
}

test_clean_cues_keeps_non_latin_and_accented_text() {
    _setup
    printf '1\n00:00:00,000 --> 00:00:02,000\n日本語\n\n2\n00:00:02,000 --> 00:00:04,000\ncafé\n\n3\n00:00:04,000 --> 00:00:06,000\n...\n' > "$TEST_TMPDIR/a.srt"
    _clean_subtitle_cues "$TEST_TMPDIR/a.srt" srt
    local out; out="$(cat "$TEST_TMPDIR/a.srt")"
    assert_contains "日本語" "$out" "clean cues: Japanese text kept"
    assert_contains "café" "$out" "clean cues: accented text kept"
    assert_equals "1" "$_SUBTITLE_REMOVED_CUES" "clean cues: only the dots were removed"
    _teardown
}

test_clean_cues_vtt_keeps_header_and_cue_ids() {
    _setup
    printf 'WEBVTT\n\nintro\n00:00:00.000 --> 00:00:02.000\nHello\n\n00:00:02.000 --> 00:00:04.000\n.\n' > "$TEST_TMPDIR/a.vtt"
    _clean_subtitle_cues "$TEST_TMPDIR/a.vtt" vtt
    local out; out="$(cat "$TEST_TMPDIR/a.vtt")"
    assert_contains "WEBVTT" "$out" "clean cues (vtt): header kept"
    assert_contains "intro" "$out" "clean cues (vtt): cue identifier kept"
    assert_equals "1" "$_SUBTITLE_REMOVED_CUES" "clean cues (vtt): filler removed"
    _teardown
}

test_clean_cues_txt() {
    _setup
    printf '.\n' > "$TEST_TMPDIR/a.txt"
    local rc=0; _clean_subtitle_cues "$TEST_TMPDIR/a.txt" txt || rc=$?
    assert_equals "1" "$rc" "clean cues (txt): punctuation only is no speech"
    printf 'hello\n' > "$TEST_TMPDIR/b.txt"
    rc=0; _clean_subtitle_cues "$TEST_TMPDIR/b.txt" txt || rc=$?
    assert_equals "0" "$rc" "clean cues (txt): text is speech"
    _teardown
}

test_filler_only_output_is_reported_as_no_speech() {
    _setup
    _setup_mock_whisper
    touch "$TEST_TMPDIR/quiet.mp4"
    STATS[subtitles_no_speech]=0
    MOCK_WHISPER_BODY="$_FILLER_SRT" generate_subtitles_in_directory "$TEST_TMPDIR" base srt auto false >/dev/null 2>&1
    _restore_path
    assert_file_not_exists "$TEST_TMPDIR/quiet.srt" "no speech: no subtitle file is left behind"
    assert_file_exists "$TEST_TMPDIR/.quiet.nospeech" "no speech: a hidden marker records it"
    assert_equals "1" "${STATS[subtitles_no_speech]}" "no speech: counted"
    assert_equals "0" "${STATS[subtitles_generated]}" "no speech: not counted as generated"
    _teardown
}

test_no_speech_video_is_not_retranscribed_until_the_marker_is_removed() {
    _setup
    _setup_mock_whisper
    touch "$TEST_TMPDIR/quiet.mp4"
    export MOCK_WHISPER_CALLS="$TEST_TMPDIR/calls"
    MOCK_WHISPER_BODY="$_FILLER_SRT" generate_subtitles_in_directory "$TEST_TMPDIR" base srt auto false >/dev/null 2>&1
    assert_equals "1" "$(wc -l < "$TEST_TMPDIR/calls" | tr -d ' ')" "no speech: whisper ran once"
    generate_subtitles_in_directory "$TEST_TMPDIR" base srt auto false >/dev/null 2>&1
    assert_equals "1" "$(wc -l < "$TEST_TMPDIR/calls" | tr -d ' ')" "no speech: a second run skips the video"
    rm -f "$TEST_TMPDIR/.quiet.nospeech"
    generate_subtitles_in_directory "$TEST_TMPDIR" base srt auto false >/dev/null 2>&1
    assert_equals "2" "$(wc -l < "$TEST_TMPDIR/calls" | tr -d ' ')" "no speech: removing the marker retries it"
    unset MOCK_WHISPER_CALLS
    _restore_path
    _teardown
}

test_mixed_output_keeps_the_real_cues() {
    _setup
    _setup_mock_whisper
    touch "$TEST_TMPDIR/talk.mp4"
    MOCK_WHISPER_BODY="$_MIXED_SRT" generate_subtitles_in_directory "$TEST_TMPDIR" base srt auto false >/dev/null 2>&1
    _restore_path
    assert_file_exists "$TEST_TMPDIR/talk.srt" "mixed: the subtitle is written"
    assert_contains "Hello there" "$(cat "$TEST_TMPDIR/talk.srt")" "mixed: real cues kept"
    assert_equals "0" "$(grep -c '^\.$' "$TEST_TMPDIR/talk.srt")" "mixed: filler cues removed"
    assert_file_not_exists "$TEST_TMPDIR/.talk.nospeech" "mixed: no no-speech marker"
    _teardown
}

test_failed_videos_are_listed_in_the_closing_report() {
    _setup
    _setup_mock_whisper
    touch "$TEST_TMPDIR/good.mp4" "$TEST_TMPDIR/bad.mp4"
    local out
    out=$(MOCK_WHISPER_FAIL="bad" generate_subtitles_in_directory "$TEST_TMPDIR" base srt auto false 2>&1)
    _restore_path
    assert_contains "1 video(s) failed" "$out" "failures: count reported"
    assert_contains "bad.mp4 (whisper exited with code 3)" "$out" "failures: failed video named"
    assert_file_exists "$TEST_TMPDIR/good.srt" "failures: other videos still processed"
    assert_file_not_exists "$TEST_TMPDIR/bad.srt" "failures: no subtitle left for the failed video"
    _teardown
}

test_interrupt_stops_the_run_and_removes_the_partial_subtitle() {
    _setup
    _setup_mock_whisper
    touch "$TEST_TMPDIR/a.mp4" "$TEST_TMPDIR/b.mp4"
    export MOCK_WHISPER_CALLS="$TEST_TMPDIR/calls"
    local me=$BASHPID; ( sleep 1; kill -TERM $me ) &
    local killer=$! rc=0 start=$SECONDS
    MOCK_WHISPER_SLEEP=30 generate_subtitles_in_directory "$TEST_TMPDIR" base srt auto false >/dev/null 2>&1 || rc=$?
    local took=$(( SECONDS - start ))
    kill "$killer" 2>/dev/null
    unset MOCK_WHISPER_CALLS
    _restore_path
    assert_equals "130" "$rc" "interrupt: returns 130"
    assert_equals "0" "$(( took < 10 ? 0 : 1 ))" "interrupt: stops promptly instead of finishing the file"
    assert_file_not_exists "$TEST_TMPDIR/a.srt" "interrupt: partial subtitle removed"
    # whisper ran for the first video, or the signal came before it started (none);
    # either way the second video is never started
    local calls=0
    [[ -f "$TEST_TMPDIR/calls" ]] && calls=$(wc -l < "$TEST_TMPDIR/calls" | tr -d ' ')
    assert_equals "0" "$(( calls <= 1 ? 0 : 1 ))" "interrupt: remaining videos not started"
    _teardown
}
