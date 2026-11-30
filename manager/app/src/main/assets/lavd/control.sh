#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Manual sessions only. Never sourced by a boot script.
PATH=/system/bin:/system/xbin
export PATH
ROOT=/data/adb/kazetune-lavd
SCX=/sys/kernel/sched_ext
BORE=/proc/sys/kernel/sched_bore
SESSION=$ROOT/session
BIN=$ROOT/scx_lavd

fail() { echo "$*" >&2; exit 1; }
stamp() { awk '{print $22}' "/proc/$1/stat" 2>/dev/null; }
owned() {
    [ -r "$SESSION/child" ] || return 1
    read -r pid birth < "$SESSION/child"
    case "$pid" in ''|*[!0-9]*) return 1;; esac
    [ "$pid" -gt 1 ] && [ -n "$birth" ] &&
        [ "$(stamp "$pid")" = "$birth" ] &&
        [ "$(readlink "/proc/$pid/exe")" = "$BIN" ]
}
supervised() {
    [ -r "$SESSION/supervisor" ] || return 1
    read -r supervisor birth < "$SESSION/supervisor"
    case "$supervisor" in ''|*[!0-9]*) return 1;; esac
    [ "$supervisor" -gt 1 ] && [ -n "$birth" ] &&
        [ "$(stamp "$supervisor")" = "$birth" ] &&
        tr '\000' '\n' < "/proc/$supervisor/cmdline" | grep -Fxq "$ROOT/control.sh"
}
restore() {
    if [ -r "$SESSION/bore" ] && [ -w "$BORE" ]; then
        read -r previous < "$SESSION/bore"
        case "$previous" in 0|1) echo "$previous" > "$BORE" || return 1;;
            *) return 1;;
        esac
    fi
}
clear_session() {
    rm -f "$SESSION/child" "$SESSION/supervisor" "$SESSION/bore"
    rmdir "$SESSION" 2>/dev/null
}
case "$1" in
    status)
        [ -r "$SCX/state" ] && echo supported
        [ "$(cat "$SCX/state" 2>/dev/null)" = enabled ] && echo active
        if owned || supervised; then echo owned; fi
        name=$(cat "$SCX/root/ops" 2>/dev/null)
        [ -n "$name" ] && echo "name=$name"
        exit 0
        ;;
    start)
        umask 077
        [ ! -L "$ROOT" ] || fail "Invalid LAVD runtime directory"
        mkdir -p "$ROOT" || fail "Could not prepare LAVD runtime directory"
        chmod 700 "$ROOT" || exit 1
        # mksh closes nonstandard descriptors across exec. Use stdin for the
        # installation/startup lock; this script never reads commands from stdin.
        exec 0> "$ROOT/launch.lock"
        flock -n 0 || fail "A LAVD session is already starting"
        [ "$(cat "$SCX/state" 2>/dev/null)" = disabled ] || fail "Another scheduler is active or sched_ext is unavailable"
        [ -r /sys/kernel/btf/vmlinux ] || fail "Kernel BTF is unavailable"
        if [ -d "$SESSION" ]; then
            owned && fail "LAVD is already running"
            supervised && fail "A LAVD session is still starting or stopping"
            restore || fail "Could not restore BORE from the previous session"
            clear_session || fail "Could not clear the previous session"
        fi
        if [ -n "$2" ]; then
            cp "$2" "$BIN.new" || fail "Could not stage LAVD"
            echo "$3  $BIN.new" | sha256sum -c - || fail "LAVD digest check failed"
            chmod 700 "$BIN.new" && mv "$BIN.new" "$BIN" || exit 1
            cp "$0" "$ROOT/control.sh" || exit 1
            chmod 600 "$ROOT/control.sh" || exit 1
        fi
        [ -x "$BIN" ] || fail "LAVD payload is unavailable"
        mkdir "$SESSION" || fail "A session is already starting"
        nohup /system/bin/sh "$ROOT/control.sh" run > "$ROOT/lavd.log" 2>&1 < /dev/null &
        count=0
        while [ "$count" -lt 100 ]; do
            if owned && [ "$(cat "$SCX/state" 2>/dev/null)" = enabled ]; then
                exit 0
            fi
            [ -d "$SESSION" ] || break
            sleep 0.1
            count=$((count + 1))
        done
        # A slow start must not attach later after the UI reports failure.
        if owned; then kill -INT "$pid"; fi
        if supervised; then kill -TERM "$supervisor"; fi
        fail "LAVD did not start. See /data/adb/kazetune-lavd/lavd.log"
        ;;
    run)
        umask 077
        echo "$$ $(stamp $$)" > "$SESSION/supervisor" || exit 1
        finish() {
            trap '' INT TERM HUP
            if [ -n "$child" ]; then
                kill -TERM "$child" 2>/dev/null
                wait "$child" 2>/dev/null
            fi
            restore || { echo "BORE restore failed" >&2; exit 1; }
            clear_session
        }
        trap finish EXIT
        trap 'exit 0' INT TERM HUP
        [ "$(cat "$SCX/state" 2>/dev/null)" = disabled ] || exit 1
        if [ -r "$BORE" ]; then
            cat "$BORE" > "$SESSION/bore" || exit 1
            echo 0 > "$BORE" || exit 1
        fi
        "$BIN" &
        child=$!
        echo "$child $(stamp "$child")" > "$SESSION/child"
        wait "$child"
        result=$?
        child=
        exit "$result"
        ;;
    stop)
        if supervised; then
            kill -TERM "$supervisor" || fail "Could not stop LAVD supervisor"
        elif owned; then
            kill -INT "$pid" || fail "Could not stop LAVD"
        else
            fail "No manager-owned LAVD process; refusing to signal another process"
        fi
        count=0
        while [ "$count" -lt 100 ]; do
            if ! owned && ! supervised; then
                restore || fail "Could not restore BORE"
                [ ! -d "$SESSION" ] || clear_session
                exit 0
            fi
            sleep 0.1
            count=$((count + 1))
        done
        fail "LAVD is still stopping; refresh its status"
        ;;
    *) fail "Expected status, start or stop";;
esac
