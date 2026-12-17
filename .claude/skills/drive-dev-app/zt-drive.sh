#!/usr/bin/env bash
# Drive an in-flight `bin/run` dev build of ZenTerm.
#
# Run from the worktree root. The target must be a ZenTerm binary under that
# worktree's .build/ directory. Every input action checks the frontmost pid
# immediately before sending.
set -euo pipefail

die() { echo "✗ $*" >&2; exit 1; }
note() { echo "▸ $*"; }

# ---------------------------------------------------------------- blast radius
#
# This script's total power over the machine is "put one line in a shell and press
# Return". That line is therefore the entire security boundary, and it is worth more
# than the focus guard: the focus guard stops input reaching the WRONG window, this
# stops dangerous input reaching ANY window.
#
# TCC attributes Accessibility and Screen Recording to the responsible process,
# which for a shell in a pane is the host app's bundled ZenTerm Server.app. So these grants outlive
# this script and apply to anything running in any pane. Keep the boundary narrow.

[ "$(id -u)" -eq 0 ] && die "refusing to run as root"

# Text that must never be pasted into a shell, whatever the caller intended.
# Deliberately blunt: a runbook fixture never needs any of it, so a false positive
# costs a rephrase and a false negative costs the machine.
readonly FORBIDDEN=(
    'rm[[:space:]]+-[[:alnum:]]*[rf]'   # rm -rf / rm -f
    '\bsudo\b' '\bsu\b' '\bdoas\b'
    '\bdd\b' '\bmkfs' '\bdiskutil\b' '\bfdisk\b' '\bnewfs'
    '>[[:space:]]*/dev/(disk|rdisk)'    # redirection into a raw device
    '\bshutdown\b' '\breboot\b' '\bhalt\b'
    '\bkillall\b' 'kill[[:space:]]+-9[[:space:]]+-1'
    '\bchmod[[:space:]]+-R\b' '\bchown[[:space:]]+-R\b'
    '\bcsrutil\b' '\bspctl\b' '\btccutil\b' '\bnvram\b'
    '\blaunchctl[[:space:]]+(unload|bootout)\b'
    '\bdefaults[[:space:]]+delete\b'
    '\bgit[[:space:]]+(push|reset[[:space:]]+--hard|clean)\b'
    ':\(\)\{.*\|.*&.*\};:'             # fork bomb
    '\bcurl\b.*\|[[:space:]]*(sh|bash|zsh)'   # curl | sh
    '\bwget\b.*\|[[:space:]]*(sh|bash|zsh)'
)

validate_text() {
    local text="$1"
    # One line only. A newline is a second command the caller did not declare, and
    # is how an innocuous-looking string smuggles one in.
    case "$text" in
        *$'\n'*|*$'\r'*) die "refusing multi-line input — send one command per call" ;;
    esac
    [ ${#text} -gt 2000 ] && die "refusing input over 2000 chars"
    # Counted, not `grep -q`, for the same pipefail/SIGPIPE reason as `verify-symbol`. Here the
    # failure would be silent and the wrong way round: a denied pattern reading as allowed.
    local pat hits
    for pat in "${FORBIDDEN[@]}"; do
        hits=$(printf '%s' "$text" | grep -cE "$pat" || true)
        if [ "${hits:-0}" -gt 0 ]; then
            die "refusing dangerous input (matched /$pat/): $text"
        fi
    done
    # Fixtures belong in a scratch dir. A runbook that writes into the repo or the
    # home directory is doing something it should be doing from the tool shell.
    case "$text" in
        *"$HOME/Desktop"*|*"$HOME/Documents"*|*"$HOME/Library"*)
            die "refusing input touching a real home directory: $text" ;;
    esac
    return 0
}

# Never let a hung UI wedge the run. Every osascript call goes through this.
#
# The timeout is hand-rolled because `timeout(1)` is GNU coreutils and is NOT on a stock
# macOS. Shelling out to it made every call here fail with "command not found", which read
# as "the app would not respond" and silently drove nothing at all.
osa() {
    local out rc tmp waited=0 pid timeout=10
    if [[ "${1:-}" == --timeout ]]; then
        local requested="$2"
        timeout=$((requested < timeout ? requested : timeout))
        shift 2
    fi
    tmp=$(mktemp -t ztosa)
    osascript "$@" >"$tmp" 2>&1 &
    pid=$!
    while kill -0 "$pid" 2>/dev/null && [ "$waited" -lt "$((timeout * 10))" ]; do
        sleep 0.1
        waited=$((waited + 1))
    done
    if kill -0 "$pid" 2>/dev/null; then
        kill -9 "$pid" 2>/dev/null || true
        rm -f "$tmp"
        die "osascript timed out after ${timeout}s (hung UI?)"
    fi
    # `|| rc=$?` rather than a bare `wait`: under `set -e` a non-zero wait aborts the script
    # before `rc` is ever read, so the die below never runs and the real osascript error is
    # swallowed. That turned a denied-permission error into a silent exit 1.
    rc=0
    wait "$pid" || rc=$?
    out=$(cat "$tmp")
    rm -f "$tmp"
    [ "$rc" -ne 0 ] && die "osascript failed: ${out:-<no output>}"
    printf '%s' "$out"
}

# A runaway loop that keeps synthesizing input is its own hazard. Cap the session.
ACTION_COUNT_FILE="${TMPDIR:-/tmp}/zt-drive-actions.$$"
readonly MAX_ACTIONS=200
count_action() {
    local n=0
    [ -f "$ACTION_COUNT_FILE" ] && n=$(cat "$ACTION_COUNT_FILE")
    n=$((n + 1)); echo "$n" > "$ACTION_COUNT_FILE"
    [ "$n" -gt "$MAX_ACTIONS" ] && die "action cap ($MAX_ACTIONS) reached — something is looping"
    return 0
}

# ---------------------------------------------------------------- target

pid_executable() {
    local pid="$1" path="${2:-}" rc=0
    [[ "$pid" =~ ^[0-9]+$ ]] || return 1
    if [[ $# -eq 1 ]]; then
        path=$(ps -ww -o comm= -p "$pid") || return 1
    fi
    case "$path" in
        /*/ZenTerm) ;;
        /*) return 1 ;;
        ZenTerm|*/ZenTerm)
            path=$(python3 - "$pid" <<'PY'
import ctypes
import sys

proc_pidpath = ctypes.CDLL('/usr/lib/libSystem.B.dylib').proc_pidpath
proc_pidpath.argtypes = (ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32)
proc_pidpath.restype = ctypes.c_int
path = ctypes.create_string_buffer(4096)
if proc_pidpath(int(sys.argv[1]), path, len(path)) <= 0:
    sys.exit(3)
sys.stdout.buffer.write(path.value + b'\n')
PY
            ) || rc=$?
            [[ "$rc" -ne 3 ]] || return 1
            [[ "$rc" -eq 0 ]] || return 2 ;;
        *) return 1 ;;
    esac
    [[ "$path" == /*/ZenTerm ]] || return 1
    printf '%s\n' "$path"
}

# Return 1 when no build matches and 2 when the target cannot be determined.
target_pid() {
    local worktree processes pid path directory rc target=""
    worktree=$(pwd -P) || return 2
    [[ -d "$worktree/.build" ]] || return 1
    processes=$(ps -Aww -o pid=,comm=) || return 2
    while IFS=$' \t' read -r pid path; do
        [[ "${path##*/}" == ZenTerm ]] || continue
        rc=0
        path=$(pid_executable "$pid" "$path") || rc=$?
        [[ "$rc" -ne 2 ]] || return 2
        [[ "$rc" -eq 0 && ! -L "$path" ]] || continue
        directory=$(cd -P -- "${path%/*}" 2>/dev/null && pwd -P) || continue
        while [[ -n "$directory" && ! "${directory%/*}" -ef "$worktree" ]]; do
            directory=${directory%/*}
        done
        [[ -n "$directory" && "$directory" -ef "$worktree/.build" ]] || continue
        if [[ -n "$target" ]]; then
            printf 'More than one ZenTerm in %s/.build/ (pids %s and %s).\n' "$worktree" "$target" "$pid" >&2
            return 2
        fi
        target=$pid
    done <<< "$processes"
    [[ -n "$target" ]] || return 1
    printf '%s\n' "$target"
}

require_target() {
    local t rc=0
    t=$(target_pid) || rc=$?
    [[ "$rc" -ne 1 ]] || die "no dev build running in this worktree. Launch one with $0 launch"
    [[ "$rc" -eq 0 ]] || die "could not select this worktree's dev build"
    printf '%s\n' "$t"
}

# ---------------------------------------------------------------- focus guard

_focus() {
    osa -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $1) to true" >/dev/null
    sleep 0.8
}

_frontmost_pid() {
    osa -e 'tell application "System Events" to get unix id of first process whose frontmost is true'
}

# Focus the target and PROVE it is frontmost. Every input action calls this
# immediately before sending. A stale check is worthless: focus is racy, so the
# gap between proving and sending must stay as small as possible.
guard() {
    local t="$1" got
    _focus "$t"
    got=$(_frontmost_pid)
    [ "$got" = "$t" ] || die "refusing to send input: frontmost is pid $got, expected $t"
}

# ---------------------------------------------------------------- commands

# Probe UI-element access, not the process list. Reading `name of first process whose
# frontmost is true` succeeds WITHOUT assistive access, so it reported "granted" while
# every keystroke failed with error 1002. Touching a UI element needs the same permission
# sending input does, and fails with -25211 when it is missing.
has_accessibility() {
    osascript -e 'tell application "System Events" to tell (first process whose frontmost is true) to count of windows' >/dev/null 2>&1
}

has_screen_recording() {
    local tmp; tmp=$(mktemp -t ztshot).png
    screencapture -x -o "$tmp" >/dev/null 2>&1 && [ -s "$tmp" ]
    local got=$?
    rm -f "$tmp"
    return $got
}

cmd_preflight() {
    local ok=0
    if has_accessibility; then
        note "Accessibility: granted (UI elements reachable)"
    else
        echo "✗ Accessibility: DENIED — keystrokes fail with error 1002, nothing is driven." >&2
        ok=1
    fi
    if has_screen_recording; then
        note "Screen Recording: granted"
    else
        echo "✗ Screen Recording: DENIED — screenshots fail, so a failed step cannot be diagnosed." >&2
        ok=1
    fi
    [ "$ok" -ne 0 ] && echo "  Grant each missing one in turn: zt-drive.sh grant accessibility, then grant screen-recording." >&2
    local t path rc=0
    t=$(target_pid) || rc=$?
    case "$rc" in
        0)
            if path=$(pid_executable "$t"); then
                note "target: pid $t ($path)"
            else
                echo "✗ Could not resolve the executable for pid $t." >&2
                ok=1
            fi ;;
        1) note "target: none running in this worktree" ;;
        *) ok=1 ;;
    esac
    note "other ZenTerm instances (never targeted):"
    ps -Ao pid,comm | grep -E "MacOS/ZenTerm" | grep -v grep | sed 's/^/    /' || echo "    none"
    return $ok
}

# macOS never prompts for these, so open the one pane and leave the approval to Drew.
cmd_grant() {
    local pane
    case "${1:-}" in
        accessibility)    has_accessibility && { note "Accessibility: already granted"; return 0; }; pane=Privacy_Accessibility ;;
        screen-recording) has_screen_recording && { note "Screen Recording: already granted"; return 0; }; pane=Privacy_ScreenCapture ;;
        *) die "usage: zt-drive.sh grant accessibility|screen-recording" ;;
    esac
    open "x-apple.systempreferences:com.apple.preference.security?$pane"
    note "opened System Settings > Privacy & Security for $1."
    note "if it lands elsewhere (macOS moves these panes), search Settings for the permission's name."
    note "turn on ZenTerm Server, the copy inside the app hosting this pane (a bin/run host: that worktree's Server/zenterm-server), then reply done. A toggle may need off and on again."
}

# A pane closes on any exit, and `zen wait <token>` still reads how it ended; a zen without `pane run` gets a tab.
pane_token() { sed -n 's/.*"pane" *: *\([0-9][0-9]*\).*/\1/p'; }

cmd_launch() {
    [ -x bin/run ] || die "run this from the worktree root (no bin/run here)"
    local worktree t rc=0 response pane="" wait_for_exit=false log child
    local deadline remaining pause windows startup_pid="" failure=""
    local timeout=120
    local exited_reason='reason"?[[:space:]]*:[[:space:]]*"?exited'
    worktree=$(pwd -P) || die "could not resolve the worktree path"
    t=$(target_pid) || rc=$?
    [[ "$rc" -ne 0 ]] || die "this worktree's dev build is already running (pid $t)"
    [[ "$rc" -eq 1 ]] || die "could not select this worktree's dev build"

    if [ -n "${ZEN_CONTROL_SOCK:-}" ] && command -v zen >/dev/null 2>&1; then
        if response=$(zen pane run --name dev-build --cwd "$worktree" -- exec "$worktree/bin/run"); then
            pane=$(pane_token <<< "$response")
            [[ -n "$pane" ]] || die "zen pane run returned no pane token: $response"
            note "launching bin/run in pane dev-build ($pane)"
        else
            printf 'zen pane run failed (exit %s). Trying zen tab new.\n' "$?" >&2
            response=$(zen tab new --cwd "$worktree" --cmd "exec $(printf '%q' "$worktree/bin/run")") \
                || die "zen tab new failed (exit $?)"
            pane=$(pane_token <<< "$response")
            [[ -n "$pane" ]] || die "zen tab new returned no pane token: $response"
            note "launching bin/run in a ZenTerm tab (pane $pane)"
        fi
        wait_for_exit=true
    else
        log=$(mktemp -t zt-drive-run) || die "could not create a build log"
        note "launching bin/run in the background. Log: $log"
        nohup bin/run >"$log" 2>&1 &
        child=$!
    fi

    deadline=$((SECONDS + timeout))
    while :; do
        rc=0
        t=$(target_pid) || rc=$?
        [[ "$rc" -le 1 ]] || die "could not select this worktree's dev build"
        if [[ -n "$startup_pid" && "$startup_pid" != "$t" ]]; then
            failure="pid $startup_pid exited before opening a window"
            break
        fi
        if [[ "$rc" -eq 0 ]]; then
            startup_pid=$t
            remaining=$((deadline - SECONDS))
            if ! windows=$(osa --timeout "$((remaining > 0 ? remaining : 1))" \
                -e 'tell application "System Events"' \
                -e "set matches to every process whose unix id is $t" \
                -e 'if matches is {} then return 0' \
                -e 'return count of windows of item 1 of matches' \
                -e 'end tell' 2>&1); then
                failure="could not check for a window from pid $t: $windows"
                break
            fi
            if [[ "$windows" =~ ^[1-9][0-9]*$ ]]; then
                note "up: pid $t"
                return 0
            fi
        fi

        remaining=$((deadline - SECONDS))
        (( remaining > 0 )) || break
        pause=$((remaining < 2 ? remaining : 2))

        if "$wait_for_exit"; then
            rc=0
            response=$(zen wait "$pane" --timeout "$pause") || rc=$?
            if [[ "$rc" -eq 4 || ("$rc" -eq 0 && "$response" =~ $exited_reason) ]]; then
                printf '%s\n' "$response" >&2
                die "bin/run exited before a dev window opened in pane $pane (zen wait exit $rc)"
            fi
            [[ "$rc" -ne 5 ]] || continue
            printf 'zen wait did not confirm that pane %s exited (exit %s). Checking for the build process.\n' \
                "$pane" "$rc" >&2
            wait_for_exit=false
        fi
        if [[ -z "$pane" ]] && ! kill -0 "$child" 2>/dev/null; then
            rc=0
            wait "$child" || rc=$?
            cat "$log" >&2
            die "bin/run exited $rc before a dev window opened. Log: $log"
        fi
        sleep "$pause"
    done
    if [[ -n "$pane" ]]; then
        zen pane read --pane "$pane" --lines 40 >&2 || true
    else
        cat "$log" >&2
    fi
    [[ -z "$failure" ]] || die "$failure"
    if [[ -n "$startup_pid" ]]; then
        die "pid $startup_pid did not open a window within $timeout seconds"
    fi
    die "this worktree's dev build did not start within $timeout seconds"
}

# Prove the RUNNING binary contains a symbol your change introduced. Without this
# you can run a whole runbook against a stale build and learn nothing.
cmd_verify_symbol() {
    local sym="${1:?usage: verify-symbol <symbol>}" t path
    t=$(require_target)
    path=$(pid_executable "$t") || die "could not resolve the executable for pid $t"
    note "binary: $path"
    note "built:  $(stat -f '%Sm' "$path")"
    # No `grep -q` on a pipe under `set -o pipefail`: grep exits at the first match, the
    # producer takes SIGPIPE, and the pipeline reports failure even though the symbol matched.
    # That made this check incapable of ever succeeding, which is worse than not having it:
    # it reports "stale build" against a binary compiled seconds ago. Count instead, so the
    # reader consumes the whole stream.
    local hits
    hits=$(nm -a "$path" 2>/dev/null | grep -ci -- "$sym" || true)
    [ "${hits:-0}" -eq 0 ] && hits=$(strings "$path" 2>/dev/null | grep -ci -- "$sym" || true)
    if [ "${hits:-0}" -gt 0 ]; then
        note "symbol '$sym' PRESENT ($hits hits) — this build has the change"
    else
        die "symbol '$sym' MISSING — the running build predates your change"
    fi
}

# Send a command line to the focused pane.
#
# Clipboard paste, never per-character `keystroke`: System Events drops characters
# on long strings (observed turning `python3` into `nepython3`). The clipboard is
# saved and restored so this does not clobber the user's.
# Pastes validated text into whatever has focus; `run` adds Return, `paste` leaves the line unsent.
paste_text() {
    local text="$1" submit="$2" t saved
    validate_text "$text"
    count_action
    t=$(require_target)
    saved=$(pbpaste 2>/dev/null || true)
    printf '%s' "$text" | pbcopy
    guard "$t"
    osa -e 'tell application "System Events" to keystroke "v" using {command down}' >/dev/null
    sleep 0.4
    [ "$submit" = submit ] && osa -e 'tell application "System Events" to key code 36' >/dev/null
    sleep 0.3
    printf '%s' "$saved" | pbcopy
    if [ "$submit" = submit ]; then note "sent: $text"; else note "pasted: $text"; fi
}

cmd_run() { paste_text "${1:?usage: run <command>}" submit; }

cmd_paste() { paste_text "${1:?usage: paste <text>}" ""; }

# chord <key> <comma-separated mods>   e.g. chord w command   |   chord '\' command,shift
# No default modifier: a bare letter read as a ⌘ chord once sent ⌘W where text was meant.
cmd_chord() {
    local key="${1:?usage: chord <key> <mods>}" mods="${2:?chord needs its modifiers, e.g. chord f command; type text with paste}" t applemods=""
    # A chord is a single key plus modifiers. Anything longer is text trying to
    # arrive through the path that skips validate_text.
    [ ${#key} -eq 1 ] || die "chord takes a single key, got: $key"
    case "$mods" in
        *[!a-z,]*) die "modifiers must be comma-separated words (command,shift,option,control)" ;;
    esac
    count_action
    t=$(require_target)
    IFS=',' read -ra parts <<< "$mods"
    for m in "${parts[@]}"; do
        case "$m" in
            command|shift|option|control) applemods+="${applemods:+, }$m down" ;;
            *) die "unknown modifier: $m" ;;
        esac
    done
    guard "$t"
    osa -e "tell application \"System Events\" to keystroke \"$key\" using {$applemods}" >/dev/null
    note "chord: $mods+$key"
}

# A named non-printable key, by key code. Allowlisted so no key reaches the app
# that a runbook step does not need.
cmd_key() {
    local name="${1:?usage: key <return|escape|tab|space|up|down|left|right> [mods]}" mods="${2:-}" code t applemods=""
    case "$name" in
        return) code=36 ;; escape) code=53 ;; tab) code=48 ;; space) code=49 ;;
        up) code=126 ;; down) code=125 ;; left) code=123 ;; right) code=124 ;;
        *) die "key takes return, escape, tab, space or an arrow, got: $name" ;;
    esac
    case "$mods" in
        *[!a-z,]*) die "modifiers must be comma-separated words (command,shift,option,control)" ;;
    esac
    count_action
    t=$(require_target)
    if [ -n "$mods" ]; then
        IFS=',' read -ra parts <<< "$mods"
        for m in "${parts[@]}"; do
            case "$m" in
                command|shift|option|control) applemods+="${applemods:+, }$m down" ;;
                *) die "unknown modifier: $m" ;;
            esac
        done
    fi
    guard "$t"
    if [ -n "$applemods" ]; then
        osa -e "tell application \"System Events\" to key code $code using {$applemods}" >/dev/null
    else
        osa -e "tell application \"System Events\" to key code $code" >/dev/null
    fi
    note "key: ${mods:+$mods+}$name"
}

# Pointer events need CGEvent, which osascript cannot post. The helper is compiled from
# source beside this script on first use, so no binary is checked in.
pointer_bin() {
    local src bin
    src="$(cd "$(dirname "$0")" && pwd)/pointer.swift"
    bin="${TMPDIR:-/tmp}/zt-drive-pointer"
    if [ ! -x "$bin" ] || [ "$src" -nt "$bin" ]; then
        swiftc -O "$src" -o "$bin" >/dev/null 2>&1 || die "could not compile $src"
    fi
    echo "$bin"
}

# The target's front window as "x y w h" in global points, top-left origin.
_window_frame() {
    local t="$1" raw
    raw=$(osa -e "tell application \"System Events\" to tell (first process whose unix id is $t) to get {position, size} of window 1")
    echo "$raw" | tr -d ' ' | tr ',' ' '
}

cmd_window() {
    local t; t=$(require_target)
    _focus "$t"
    note "window: $(_window_frame "$t")"
}

# Pointer input goes only to a point inside the target's own window, given
# window-relative, so a stray coordinate can never land in another app.
_pointer() {
    local verb="$1" wx="${2:?usage: $1 <x> <y> (window-relative points)}" wy="${3:?usage: $1 <x> <y>}" t fx fy fw fh
    case "$wx$wy" in *[!0-9.]*) die "coordinates must be non-negative numbers" ;; esac
    count_action
    t=$(require_target)
    guard "$t"
    read -r fx fy fw fh <<< "$(_window_frame "$t")"
    awk -v x="$wx" -v y="$wy" -v w="$fw" -v h="$fh" 'BEGIN { exit !(x >= 1 && y >= 1 && x < w - 1 && y < h - 1) }' \
        || die "refusing: ($wx,$wy) is outside the target window (${fw}x${fh})"
    local gx gy
    gx=$(awk -v a="$fx" -v b="$wx" 'BEGIN { print a + b }')
    gy=$(awk -v a="$fy" -v b="$wy" 'BEGIN { print a + b }')
    got=$(_frontmost_pid)
    [ "$got" = "$t" ] || die "refusing to send input: frontmost is pid $got, expected $t"
    "$(pointer_bin)" "$verb" "$gx" "$gy" || die "pointer $verb failed"
    note "$verb: ($wx,$wy) in window"
}
cmd_click() { _pointer click "$@"; }
cmd_hover() { _pointer move "$@"; }

# Hold an arrow key: a real keyDown, then autorepeat keyDowns, then keyUp.
cmd_hold() {
    local name="${1:?usage: hold <up|down|left|right> <repeats>}" n="${2:?usage: hold <arrow> <repeats>}" code t
    case "$name" in up) code=126 ;; down) code=125 ;; left) code=123 ;; right) code=124 ;;
        *) die "hold takes an arrow" ;; esac
    count_action
    t=$(require_target)
    guard "$t"
    "$(pointer_bin)" repeat-key "$code" "$n" || die "hold failed"
    note "hold: $name x$n"
}

# Screenshot only the target's window.
cmd_wshot() {
    local out="${1:-/tmp/zt-drive-wshot.png}" t fx fy fw fh
    t=$(require_target)
    _focus "$t"
    read -r fx fy fw fh <<< "$(_window_frame "$t")"
    screencapture -x -o -R"$fx,$fy,$fw,$fh" "$out" || die "screencapture failed"
    note "$out (${fw}x${fh} points)"
}

cmd_shot() {
    local out="${1:-/tmp/zt-drive-shot.png}" t
    t=$(require_target)
    _focus "$t"
    screencapture -x -o "$out" || die "screencapture failed (Screen Recording permission?)"
    note "$out"
}

# Poll for a condition. NEVER sleep-then-look-once: that is both a flake on a loaded
# machine and a tax on every passing run.
cmd_waitgone() {
    local pid="${1:?usage: waitgone <pid> [timeout]}" timeout="${2:-30}" start
    start=$(date +%s)
    while [ $(( $(date +%s) - start )) -lt "$timeout" ]; do
        kill -0 "$pid" 2>/dev/null || { note "pid $pid gone after $(( $(date +%s) - start ))s"; return 0; }
        sleep 0.5
    done
    die "pid $pid still alive after ${timeout}s"
}

cmd_port() {
    local p="${1:?usage: port <number>}"
    if lsof -i ":$p" -sTCP:LISTEN >/dev/null 2>&1; then echo LISTENING; else echo free; fi
}

cmd_quit() {
    local t; t=$(require_target)
    count_action
    guard "$t"
    osa -e 'tell application "System Events" to keystroke "q" using {command down}' >/dev/null
    note "sent ⌘Q to pid $t"
}

# Always run this at the end. Anything spawned for a runbook is the runbook's to
# clean up, and a leaked fixture is the user's machine, not a tidiness problem.
cmd_sweep() {
    local t rc=0
    t=$(target_pid) || rc=$?
    [[ "$rc" -ne 2 ]] || die "could not select this worktree's dev build"
    note "worktree ZenTerm:  ${t:-none}"
    note "high-CPU orphans:  $(ps -Ao pid,ppid,%cpu,comm | awk '$2==1 && $3>50 {print $1}' | tr '\n' ' ' || echo none)"
    note "check your own fixtures by name, e.g.: pgrep -fl slowserver.py"
}

case "${1:-}" in
    preflight)      shift; cmd_preflight "$@" ;;
    grant)          shift; cmd_grant "$@" ;;
    launch)         shift; cmd_launch "$@" ;;
    verify-symbol)  shift; cmd_verify_symbol "$@" ;;
    run)            shift; cmd_run "$@" ;;
    paste)          shift; cmd_paste "$@" ;;
    chord)          shift; cmd_chord "$@" ;;
    key)            shift; cmd_key "$@" ;;
    window)         shift; cmd_window "$@" ;;
    click)          shift; cmd_click "$@" ;;
    hover)          shift; cmd_hover "$@" ;;
    hold)           shift; cmd_hold "$@" ;;
    wshot)          shift; cmd_wshot "$@" ;;
    shot)           shift; cmd_shot "$@" ;;
    waitgone)       shift; cmd_waitgone "$@" ;;
    port)           shift; cmd_port "$@" ;;
    quit)           shift; cmd_quit "$@" ;;
    sweep)          shift; cmd_sweep "$@" ;;
    target)         require_target ;;
    *) cat >&2 <<EOF
usage: zt-drive.sh <command>

  preflight              check TCC permissions and list instances
  grant <permission>     open Settings for accessibility|screen-recording, unless already granted
  launch                 start bin/run and wait for this worktree's dev window
  verify-symbol <sym>    prove the RUNNING binary contains your change
  target                 print the pid of this worktree's dev build

  run <command>          paste a command line into the focused pane and press Return
  paste <text>           paste validated text into the focused field, no Return
  chord <key> <mods>     e.g. chord w command | chord '\\' command,shift (mods required)
  key <name> [mods]      return|escape|tab|space|up|down|left|right, e.g. key return command
  click <x> <y>          click at a point in the dev window (window-relative points)
  hover <x> <y>          move the pointer there
  hold <arrow> <n>       hold an arrow key for n repeats
  window                 print the dev window's frame
  quit                   send ⌘Q

  shot [path]            screenshot to inspect state
  wshot [path]           screenshot of the dev window only (2x pixels per point)
  waitgone <pid> [secs]  poll until a pid exits
  port <number>          LISTENING | free
  sweep                  report anything left running
EOF
       exit 2 ;;
esac
