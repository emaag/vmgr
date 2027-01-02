#!/usr/bin/env bash
# Integration tests for the interactive menus: single-keypress input (no Enter),
# Esc to go back, and plain mode. Drives the real script in a pseudo-terminal.
# Skipped when python3 (for the pty module) is not available.

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh"

_setup() {
    TEST_TMPDIR="$(mktemp -d)"
    cat > "$TEST_TMPDIR/drive.py" <<'PY'
import os, pty, re, select, sys, time

script, keys = sys.argv[1], sys.argv[2]
keys = keys.encode().decode('unicode_escape').encode('latin1')
pid, fd = pty.fork()
if pid == 0:
    os.environ['TERM'] = 'xterm-256color'
    os.environ['COLUMNS'] = '100'
    if os.environ.get('DRV_PATH'):
        os.environ['PATH'] = os.environ['DRV_PATH'] + ':' + os.environ['PATH']
    if os.environ.get('DRV_ROWS'):
        import fcntl, struct, termios
        fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack('HHHH', int(os.environ['DRV_ROWS']), 100, 0, 0))
    os.execvp('bash', ['bash', script, '-i'])

def drain(first_wait, quiet):
    """Read until `quiet` seconds pass with no output, but wait up to
    `first_wait` for the first byte (the app can be slow under load)."""
    out = b''
    wait = first_wait
    while select.select([fd], [], [], wait)[0]:
        try:
            chunk = os.read(fd, 65536)
        except OSError:
            break
        if not chunk:
            break
        out += chunk
        wait = quiet
    return out.decode(errors='replace')

log = drain(20.0, 0.6)
# Arrow sequences and short keys go one at a time; long typed text in one write
for k in re.findall(rb'\x1b\[[A-D]|[^\x1b\r]{8,}|.', keys, re.S):
    os.write(fd, k)
    time.sleep(0.4)
    log += drain(0.6, 0.5)
log += drain(1.0, 0.8)
done = 0
if 'Goodbye' in log:
    # the app is exiting: give it a moment to finish
    end = time.time() + 5.0
    while time.time() < end:
        done, _ = os.waitpid(pid, os.WNOHANG)
        if done != 0:
            break
        time.sleep(0.1)
else:
    done, _ = os.waitpid(pid, os.WNOHANG)
text = re.sub(r'\x1b\[[0-9;?]*[A-Za-z]', '', log)
if os.environ.get('DRV_FIND'):
    print('|'.join(str(text.count(t)) for t in os.environ['DRV_FIND'].split(',')))
    sys.exit(0)
print('|'.join(str(text.count(t)) for t in ('FILE OPERATIONS', 'UTILITIES', 'MAIN MENU', 'Goodbye', 'Press any key')) + f'|{int(done != 0)}')
PY
}
_teardown() { [[ -n "$TEST_TMPDIR" && -d "$TEST_TMPDIR" ]] && rm -rf "$TEST_TMPDIR"; }

# _drive KEYS -> "fileops|utilities|mainmenu|goodbye|anykey|exited"
_drive() { HOME="$TEST_TMPDIR" python3 "$TEST_TMPDIR/drive.py" "$VMGR_ROOT/video-manager-ultimate.sh" "$1" 2>/dev/null; }

if ! command -v python3 >/dev/null 2>&1 || on_windows_shell; then
    test_menu_pty_skipped() { assert_equals "1" "1" "menu pty tests skipped (no python3 or no pty)"; }
    return 0 2>/dev/null || exit 0
fi

test_pty_menu_needs_no_enter() {
    _setup
    assert_equals "1|0|1|0|0|0" "$(_drive '1')" "menu: one keypress opens File Operations"
    _teardown
}

test_pty_menu_esc_goes_back() {
    _setup
    assert_equals "1|0|2|0|0|0" "$(_drive '1\x1b')" "menu: Esc returns to the main menu"
    _teardown
}

test_pty_menu_arrows_ignored() {
    _setup
    assert_equals "0|0|1|0|0|0" "$(_drive '\x1b[A\x1b[B')" "menu: moving the highlight stays in the menu"
    _teardown
}

test_pty_menu_quit() {
    _setup
    assert_equals "0|0|1|1|0|1" "$(_drive 'q')" "menu: Q quits immediately"
    _teardown
}

test_pty_info_screen_waits_for_a_key() {
    _setup
    # Utilities > System Information shows the screen and waits instead of flashing past
    assert_equals "0|1|1|0|1|0" "$(_drive '57')" "menu: an info screen pauses for a key"
    _teardown
}

test_pty_pause_then_back_to_menu() {
    _setup
    assert_equals "0|2|1|0|1|0" "$(_drive '57x')" "menu: any key after the pause returns to the menu"
    _teardown
}

test_pty_batch_reachable_from_file_operations() {
    _setup
    # File Operations > Batch Processing > Batch Rename opens the folder queue
    assert_equals "1|1|1" "$(DRV_FIND='BATCH PROCESSING,BATCH RENAME MULTIPLE FOLDERS,Folders to process (0)' _drive '171')" \
        "menu: Batch Processing is reachable and opens an empty queue"
    _teardown
}

test_pty_batch_queue_cancels_back_to_menu() {
    _setup
    assert_equals "2" "$(DRV_FIND='BATCH PROCESSING' _drive '171q')" \
        "menu: Q on the queue returns to the Batch menu"
    _teardown
}

test_pty_batch_decline_changes_nothing() {
    _setup
    mkdir "$TEST_TMPDIR/vids"; touch "$TEST_TMPDIR/vids/studio one.mp4"
    local seen
    seen="$(DRV_FIND='BATCH PROCESSING' _drive "171t$TEST_TMPDIR/vids\\r\\rn")"
    assert_equals "2" "$seen" "batch: declining the confirm returns to the Batch menu"
    assert_file_exists "$TEST_TMPDIR/vids/studio one.mp4" "batch: declining leaves the files alone"
    _teardown
}

test_pty_batch_accept_renames() {
    _setup
    mkdir "$TEST_TMPDIR/vids"; touch "$TEST_TMPDIR/vids/studio one.mp4"
    DRV_FIND='Results' _drive "171t$TEST_TMPDIR/vids\\r\\ry" >/dev/null
    assert_file_exists "$TEST_TMPDIR/vids/[Studio] one.mp4" "batch: accepting the confirm renames the files"
    _teardown
}

# ── Reddit API setup ──────────────────────────────────────────────────────────

_setup_reddit_stub() {
    _setup
    mkdir -p "$TEST_TMPDIR/bin"
    cat > "$TEST_TMPDIR/bin/curl" <<'STUB'
#!/usr/bin/env bash
out=""; want=false; cfg=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        -w) want=true; shift 2 ;;
        -K) cfg="$(cat)"; shift 2 ;;
        *) shift ;;
    esac
done
code=401; body='{"error":401}'
case "$cfg" in *"goodClientId1234:goodSecretValue1234567890"*) code=200; body='{"access_token":"tok"}' ;; esac
[[ -n "$out" ]] && printf '%s' "$body" > "$out"
$want && printf '%s' "$code"
exit 0
STUB
    chmod +x "$TEST_TMPDIR/bin/curl"
    CONF="$TEST_TMPDIR/.vmgr-reddit.conf"
}

test_pty_reddit_menu_shows_the_api_status() {
    _setup_reddit_stub
    assert_equals "1" "$(DRV_FIND='Not set up: no galleries' DRV_PATH="$TEST_TMPDIR/bin" _drive '7')" "reddit menu: says the API is not set up"
    printf 'REDDIT_CLIENT_ID="x"\nREDDIT_CLIENT_SECRET="y"\n' > "$CONF"
    assert_equals "1" "$(DRV_FIND='API login saved' DRV_PATH="$TEST_TMPDIR/bin" _drive '7')" "reddit menu: says a login is saved"
    _teardown
}

test_pty_reddit_setup_saves_working_credentials() {
    _setup_reddit_stub
    local seen
    seen="$(DRV_FIND='Reddit login works' DRV_PATH="$TEST_TMPDIR/bin" _drive '72ngoodClientId1234\rgoodSecretValue1234567890\r')"
    assert_equals "1" "$seen" "reddit setup: reports the login works"
    assert_file_exists "$CONF" "reddit setup: the credentials file is written"
    assert_contains 'REDDIT_CLIENT_ID="goodClientId1234"' "$(cat "$CONF")" "reddit setup: the id is saved"
    assert_contains 'REDDIT_CLIENT_SECRET="goodSecretValue1234567890"' "$(cat "$CONF")" "reddit setup: the secret is saved"
    local mode; mode="$(stat -c '%a' "$CONF" 2>/dev/null || stat -f '%Lp' "$CONF")"
    assert_equals "600" "$mode" "reddit setup: the file is private"
    _teardown
}

test_pty_reddit_setup_does_not_echo_the_secret() {
    _setup_reddit_stub
    local shown
    shown="$(DRV_FIND='goodSecretValue1234567890' DRV_PATH="$TEST_TMPDIR/bin" _drive '72ngoodClientId1234\rgoodSecretValue1234567890\r')"
    assert_equals "0" "$shown" "reddit setup: the secret never appears on the screen"
    _teardown
}

test_pty_reddit_setup_rejected_credentials_are_not_saved() {
    _setup_reddit_stub
    local seen
    seen="$(DRV_FIND='Reddit rejected these credentials' DRV_PATH="$TEST_TMPDIR/bin" _drive '72nwrongClientId999\rwrongSecretValue0123456789\rn')"
    assert_equals "1" "$seen" "reddit setup: explains a rejected login"
    assert_file_not_exists "$CONF" "reddit setup: rejected credentials are not written"
    _teardown
}

test_pty_reddit_setup_can_test_and_delete_saved_credentials() {
    _setup_reddit_stub
    printf 'REDDIT_CLIENT_ID="goodClientId1234"\nREDDIT_CLIENT_SECRET="goodSecretValue1234567890"\n' > "$CONF"
    assert_equals "1" "$(DRV_FIND='The saved credentials work' DRV_PATH="$TEST_TMPDIR/bin" _drive '72t')" "reddit setup: tests the saved login"
    DRV_PATH="$TEST_TMPDIR/bin" _drive '72dy' >/dev/null
    assert_file_not_exists "$CONF" "reddit setup: delete removes the credentials"
    _teardown
}

test_pty_rename_options_menu() {
    _setup
    # File Operations > R (Rename Options) > 4 (tidy on) > 2 (dates -> yy.mm.dd) > Esc > Esc
    local out
    out=$(DRV_FIND='RENAME OPTIONS,yy.mm.dd,[5KPorn] Julia Cute (26.01.21)' _drive '1R42\033\033')
    assert_equals "1" "$(cut -d'|' -f1 <<< "$out" | sed 's/^[1-9][0-9]*$/1/')" "rename options: menu opens from File Operations"
    assert_matches '^[1-9][0-9]*$' "$(cut -d'|' -f2 <<< "$out")" "rename options: date format shown after choosing it"
    assert_matches '^[1-9][0-9]*$' "$(cut -d'|' -f3 <<< "$out")" "rename options: example shows the tidied, re-dated name"
    _teardown
}

test_pty_menu_redraws_without_blanking() {
    _setup
    # Main menu, File Operations, toggle dry run: raw output must hold no screen clear
    # after the first paint, and the toggle must show
    sed -i.bak "s/^text = .*/raw = log[log.find('MAIN MENU'):]; print(raw.count('\\\\x1b[2J'), int('Dry run ON' in raw)); sys.exit(0)/" "$TEST_TMPDIR/drive.py"
    assert_equals "0 1" "$(_drive '1d')" "menu: repaints in place, no blank screen between keys"
    _teardown
}

test_pty_menu_arrows_choose() {
    _setup
    assert_equals "1|0|1|0|0|0" "$(_drive '\r')" "menu: Enter opens the highlighted item (the first)"
    assert_equals "0|1|1|0|0|0" "$(_drive '\x1b[B\x1b[B\x1b[B\x1b[B\x1b[C')" "menu: Down four times and Right opens the fifth"
    assert_equals "1|0|2|0|0|0" "$(_drive '\r\x1b[D')" "menu: Left goes back"
    assert_equals "0|0|1|1|0|1" "$(_drive '\x1b[A\r')" "menu: Up from the first item wraps to the last (Quit)"
    _teardown
}

# A folder with one video to rename, already chosen in the menu: F, S. Then File Operations
_setup_rename_folder() {
    _setup
    mkdir -p "$TEST_TMPDIR/Videos"
    touch "$TEST_TMPDIR/Videos/studio name.mp4"
    OPEN='fs11'
}

test_pty_folder_prompt_takes_arrows() {
    _setup_rename_folder
    assert_equals "1" "$(DRV_FIND='How names will change' _drive "$OPEN"'\r')" "folder prompt: Enter uses the folder"
    assert_equals "0" "$(DRV_FIND='How names will change' _drive "$OPEN"'\x1b[C\x1b[C\r')" "folder prompt: Right twice and Enter cancels"
    assert_equals "1" "$(DRV_FIND='How names will change' _drive "$OPEN"'\x1b[C\x1b[D\r')" "folder prompt: Left goes back to the first choice"
    assert_equals "0" "$(DRV_FIND='How names will change' _drive "$OPEN"'q')" "folder prompt: Q still cancels"
    assert_equals "1" "$(DRV_FIND='How names will change' _drive "$OPEN"'\x1b[C\rs')" "folder prompt: Right and Enter opens the browser"
    _teardown
}

test_pty_yes_no_takes_arrows() {
    _setup_rename_folder
    _drive "$OPEN"'\r\r' >/dev/null
    assert_file_exists "$TEST_TMPDIR/Videos/studio name.mp4" "yes/no: Enter alone means no"
    _drive "$OPEN"'\r\x1b[D\x1b[C\r' >/dev/null
    assert_file_exists "$TEST_TMPDIR/Videos/studio name.mp4" "yes/no: back on No means no"
    _drive "$OPEN"'\r\x1b[D\r' >/dev/null
    assert_file_exists "$TEST_TMPDIR/Videos/[Studio] name.mp4" "yes/no: Left and Enter means yes"
    _teardown
}

test_pty_advanced_subtitle_settings_take_arrows() {
    _setup
    # Up from the first item is Back, Up again is soft speech
    assert_equals "1" "$(DRV_FIND='Soft speech: on' _drive '24\x1b[A\x1b[A\r')" "advanced settings: arrows choose"
    assert_equals "1" "$(DRV_FIND='Soft speech: on' _drive '24s')" "advanced settings: and so does the key"
    assert_matches '^[1-9]' "$(DRV_FIND='Current Filters' _drive '24f')" "advanced settings: F opens the filters"
    _teardown
}

test_pty_batch_folders_take_arrows() {
    _setup_rename_folder
    # Enter adds a folder (the browser opens, S takes it); Enter again runs the list
    assert_equals "1" "$(DRV_FIND='Folders to process (1)' _drive '171\rs')" "batch: Enter adds the first folder"
    assert_equals "0" "$(DRV_FIND='Folders to process (1)' _drive '171\x1b[A\rs')" "batch: Up and Enter cancels"
    _teardown
}

test_pty_sideways_photos_from_the_menu() {
    command -v exiftool >/dev/null 2>&1 || return 0
    _setup_rename_folder
    assert_equals "1" "$(DRV_FIND='No JPG photos to look at' _drive 'fs166\r')" "image operations: 6 looks for sideways photos"
    _teardown
}

test_pty_menu_keeps_its_place() {
    _setup
    # open Utilities by key, go back, Enter opens it again
    assert_equals "0|2|2|0|0|0" "$(_drive '5\x1b[D\r')" "menu: the highlight stays on the item last used"
    _teardown
}

test_pty_menu_taller_than_the_terminal() {
    _setup
    assert_equals "1|0" "$(DRV_ROWS=12 DRV_FIND='(more below),Quit' _drive '')" "menu: a short terminal says there is more"
    assert_equals "1" "$(DRV_ROWS=12 DRV_FIND='Quit' _drive '\x1b[A')" "menu: and scrolls to it"
    _teardown
}

test_pty_help_and_shortcuts() {
    _setup
    assert_equals "1|1" "$(DRV_FIND='HELP,Try these three' _drive '?')" "menu: ? explains the main menu"
    assert_equals "1|2" "$(DRV_FIND='exactly the same contents,DUPLICATE DETECTION' _drive '3?x')" "menu: ? explains a submenu and goes back to it"
    assert_matches '^[1-9]' "$(DRV_FIND='Dry run ON' _drive 'd')" "menu: D turns dry run on"
    assert_equals "1|1" "$(DRV_FIND='UNDO LAST CHANGE,No undo log found' _drive 'u')" "menu: U is undo"
    _teardown
}

test_pty_fix_what_health_found() {
    command -v ffprobe >/dev/null 2>&1 || return 0
    _setup
    local name="One/one, & it's.mp4"
    mkdir -p "$TEST_TMPDIR/lib/One" "$TEST_TMPDIR/lib/Two" "$TEST_TMPDIR/bin"
    echo junk > "$TEST_TMPDIR/lib/$name"; echo trash > "$TEST_TMPDIR/lib/Two/two.mp4"
    # stand-ins for Windows: note what would be opened
    printf '#!/bin/sh\nprintf "%%s\\n" "$2"\n' > "$TEST_TMPDIR/bin/wslpath"
    printf '#!/bin/sh\nprintf "%%s\\n" "$VMGR_OPEN" >> "%s/opened"\n' "$TEST_TMPDIR" > "$TEST_TMPDIR/bin/powershell.exe"
    chmod +x "$TEST_TMPDIR"/bin/*
    assert_equals "1" "$(DRV_FIND='Nothing to go through yet' _drive 'lf')" "health fix: says when there was no check yet"
    HOME="$TEST_TMPDIR" bash "$VMGR_ROOT/video-manager-ultimate.sh" health "$TEST_TMPDIR/lib" > "$TEST_TMPDIR/out" 2>&1
    assert_contains "press L, then F" "$(cat "$TEST_TMPDIR/out")" "health: the command says how to fix them"
    assert_equals "1|1|1" "$(DRV_FIND="FIX WHAT LIBRARY HEALTH FOUND,CANNOT BE READ (2),Opened in your player" \
        DRV_PATH="$TEST_TMPDIR/bin" _drive 'lf11p')" "health fix: from the menu to playing a video"
    assert_equals "$TEST_TMPDIR/lib/$name" "$(cat "$TEST_TMPDIR/opened" 2>/dev/null)" "health fix: the whole path is opened"
    assert_equals "1|1|1" "$(DRV_FIND="Moved to the trash: one,CANNOT BE READ (1 of 1),to the trash?" _drive 'lf11ty')" "health fix: T trashes it and shows the next one"
    assert_file_not_exists "$TEST_TMPDIR/lib/$name" "health fix: the file has moved"
    _drive 'uy' >/dev/null
    assert_file_exists "$TEST_TMPDIR/lib/$name" "health fix: U on the main menu brings it back"
    assert_equals "1" "$(DRV_FIND='Compared from start to end' _drive 'lf1?')" "health fix: ? explains the screen"
    _teardown
}
