#!/usr/bin/env bash
# Integration tests for the interactive directory browser (lib/browser.sh).
# Drives browse_directory inside a real pseudo-terminal with scripted keys.
# Skipped when python3 (for the pty module) is not available.

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh"

_PTY_DRIVER=""

_setup() {
    TEST_TMPDIR="$(mktemp -d)"
    mkdir -p "$TEST_TMPDIR/root/alpha/inner" "$TEST_TMPDIR/root/beta"
    _PTY_DRIVER="$TEST_TMPDIR/drive.py"
    cat > "$_PTY_DRIVER" <<'PY'
import os, pty, re, select, sys, time

lib, start, keys = sys.argv[1], sys.argv[2], sys.argv[3]
keys = keys.encode().decode('unicode_escape').encode('latin1')
script = (
    'export LOG_FILE=/dev/null LOG_DIR=/dev/null UNDO_LOG_DIR=/dev/null; '
    f'for f in {lib}/core.sh {lib}/platform.sh {lib}/utils.sh {lib}/theme.sh {lib}/browser.sh; do source "$f" >/dev/null 2>&1; done; '
    'BROWSER_RECENT_FILE=/dev/null; '
    f'browse_directory "{start}"; echo "RESULT rc=$? T=$TARGET_FOLDER"'
)
pid, fd = pty.fork()
if pid == 0:
    os.environ['TERM'] = 'xterm'
    os.execvp('bash', ['bash', '-c', script])

def drain(first_wait, quiet):
    """Read until `quiet` seconds pass with no output, but wait up to
    `first_wait` for the first byte (bash can be slow to start under load)."""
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
    return out

def read_until(marker, deadline):
    """Read until `marker` shows up (the browser exited) or `deadline` seconds pass."""
    out = b''
    end = time.time() + deadline
    # the rest of the marker's line may come in a later chunk
    while time.time() < end and b'\n' not in out.partition(marker)[2]:
        if select.select([fd], [], [], 0.2)[0]:
            try:
                chunk = os.read(fd, 65536)
            except OSError:
                break
            if not chunk:
                break
            out += chunk
    return out

first = drain(20.0, 0.5).decode(errors='replace')
for k in re.findall(rb'\x1b\[[A-D]|\x1b.|.', keys, re.S):
    os.write(fd, k)
    time.sleep(0.12)
if os.environ.get('DRV_TIP'):
    screen = first + drain(3.0, 0.8).decode(errors='replace')
    print(screen.count('Nothing here yet'))
    sys.exit(0)
screen = first + read_until(b'RESULT rc=', 20.0).decode(errors='replace')
m = re.search(r'RESULT rc=(\d+) T=(.*)', screen)
print(f'{m.group(1)}|{m.group(2).strip()}' if m else 'NORESULT')
PY
}
_teardown() { [[ -n "$TEST_TMPDIR" && -d "$TEST_TMPDIR" ]] && rm -rf "$TEST_TMPDIR"; }

# _drive START KEYS  ->  "rc|chosen-folder"
_drive() { python3 "$_PTY_DRIVER" "$LIB_DIR" "$1" "$2" 2>/dev/null; }

if ! command -v python3 >/dev/null 2>&1 || on_windows_shell; then
    test_browser_pty_skipped() { assert_equals "1" "1" "browser pty tests skipped (no python3 or no pty)"; }
    return 0 2>/dev/null || exit 0
fi

test_pty_enter_chooses_highlighted() {
    _setup
    assert_equals "0|$TEST_TMPDIR/root/alpha" "$(_drive "$TEST_TMPDIR/root" '\r')" \
        "browser: Enter chooses the highlighted folder"
    _teardown
}

test_pty_down_then_enter() {
    _setup
    assert_equals "0|$TEST_TMPDIR/root/beta" "$(_drive "$TEST_TMPDIR/root" '\x1b[B\r')" \
        "browser: Down then Enter chooses the second folder"
    _teardown
}

test_pty_right_opens_then_s_chooses_location() {
    _setup
    assert_equals "0|$TEST_TMPDIR/root/alpha" "$(_drive "$TEST_TMPDIR/root" '\x1b[Cs')" \
        "browser: Right opens the folder, S chooses it as the Location"
    _teardown
}

test_pty_backspace_goes_up() {
    _setup
    assert_equals "0|$TEST_TMPDIR/root" "$(_drive "$TEST_TMPDIR/root" '\x1b[C\x7fs')" \
        "browser: Backspace goes up one level"
    _teardown
}

test_pty_number_keys_do_not_navigate() {
    _setup
    assert_equals "0|$TEST_TMPDIR/root" "$(_drive "$TEST_TMPDIR/root" '2s')" \
        "browser: number keys no longer open folders"
    _teardown
}

test_pty_double_slash_normalized() {
    _setup
    assert_equals "0|/" "$(_drive "//" 's')" \
        "browser: a leading // is collapsed to /"
    _teardown
}

test_pty_cancel() {
    _setup
    assert_equals "1|" "$(_drive "$TEST_TMPDIR/root" 'q')" \
        "browser: Q cancels with a non-zero status"
    _teardown
}

test_pty_tip_shown_in_empty_start_folder() {
    _setup
    mkdir "$TEST_TMPDIR/empty"
    # No keys sent: the first screen itself carries the tip
    local with_tip without_tip
    with_tip="$(DRV_TIP=1 _drive "$TEST_TMPDIR/empty" ' ')"
    without_tip="$(DRV_TIP=1 _drive "$TEST_TMPDIR/root" ' ')"
    assert_equals "1" "$(( with_tip > 0 ? 1 : 0 ))" "browser: empty start folder shows the tip"
    assert_equals "0" "$without_tip" "browser: no tip when there is something to browse"
    _teardown
}

test_pty_typed_path_is_visible() {
    _setup
    cat > "$TEST_TMPDIR/typed.py" <<'PY'
import os,pty,select,sys,time,re
lib,start,typed=sys.argv[1:4]
s=f'export LOG_FILE=/dev/null LOG_DIR=/dev/null; for f in core platform utils theme browser; do source {lib}/$f.sh >/dev/null 2>&1; done; BROWSER_RECENT_FILE=/dev/null; browse_directory "{start}"; echo "RESULT T=$TARGET_FOLDER END"'
pid,fd=pty.fork()
if pid==0:
    os.environ['TERM']='xterm'; os.execvp('bash',['bash','-c',s])
def rd(first,q=.4):
    o=b'';w=first
    while select.select([fd],[],[],w)[0]:
        try:c=os.read(fd,65536)
        except OSError:break
        if not c:break
        o+=c;w=q
    return o.decode(errors='replace')
rd(20); os.write(fd,b't'); p=rd(3); os.write(fd,typed.encode()); shown=rd(2)
os.write(fd,b'\r'); rd(3); os.write(fd,b'\x1b[B'); rd(1); os.write(fd,b's'); end=rd(5)
m=re.search(r'RESULT T=(.*) END',end)
print(f"{int(start in p)}|{int(typed in shown)}|{m.group(1) if m else 'NORESULT'}")
PY
    assert_equals "1|1|$TEST_TMPDIR/root/alpha" \
        "$(python3 "$TEST_TMPDIR/typed.py" "$LIB_DIR" "$TEST_TMPDIR/root" alpha 2>/dev/null)" \
        "browser: T shows the current path and what is typed, then goes there"
    _teardown
}
