#!/bin/bash
# marsim-pause.sh - freeze and unfreeze the MarSim process with signals
#
# Purpose: "pause" sends SIGSTOP (kill -STOP) to MarSim's Node.js process so
#          it stops running and nothing answers until it is resumed.
#          "resume" sends SIGCONT (kill -CONT) so it carries on where it
#          stopped. This is not maintenance mode: no page is shown while
#          paused, requests just wait.
# Authors: BSIT 4A Group 4 (MarSim): Bayoca, Capitulo, Delos Reyes, Serra
# Usage:   sudo ./marsim-pause.sh pause|resume|status
#          sudo ./marsim-pause.sh --help
# AI-assisted

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
source "$SCRIPT_DIR/marsim-common.sh" || { echo "marsim-common.sh is missing" >&2; exit 1; }

usage() {
    cat << EOF
Usage: sudo $(basename "$0") pause|resume|status

Suspend or resume the running MarSim process.

Commands:
  pause    send SIGSTOP (kill -STOP) so MarSim freezes and stops answering
  resume   send SIGCONT (kill -CONT) so MarSim continues and answers again
  status   say whether MarSim is running, paused or stopped
Options:
  --help   show this help

Examples:
  sudo $(basename "$0") pause
  sudo $(basename "$0") resume

Exit status: 0 success, 1 failure (for example MarSim not running), 2 wrong usage.
EOF
}

# ---- main -------------------------------------------------------------
case "$1" in
    --help | -h) usage; exit 0 ;;
    pause | resume | status) [ $# -eq 1 ] || { usage >&2; exit 2; } ;;
    *) usage >&2; exit 2 ;;
esac

need_root "$1"
load_config
need_cmd ps kill curl

PID=$(app_pid) || die "MarSim is not running, so there is nothing to $1. Start it with: sudo $SCRIPT_DIR/marsim-service.sh start" 1
STATE=$(app_state "$PID")

case "$1" in
    status)
        if [ "$STATE" = "T" ]; then
            say "MarSim (PID $PID) is PAUSED."
        else
            say "MarSim (PID $PID) is RUNNING (state $STATE)."
        fi
        ;;
    pause)
        [ "$STATE" = "T" ] && { say "MarSim (PID $PID) is already paused."; exit 0; }
        kill -STOP "$PID" || die "kill -STOP $PID failed" 1
        sleep 1
        [ "$(app_state "$PID")" = "T" ] || die "PID $PID did not enter the stopped state." 1
        say "MarSim (PID $PID) is PAUSED (process state T)."
        say "Web check now: HTTP $(http_code "http://127.0.0.1:$APP_PORT/") (000 = no answer while paused)"
        say "Resume with: sudo $SCRIPT_DIR/marsim-pause.sh resume"
        log_event "paused PID $PID with SIGSTOP"
        ;;
    resume)
        [ "$STATE" = "T" ] || { say "MarSim (PID $PID) is not paused (state $STATE)."; exit 0; }
        kill -CONT "$PID" || die "kill -CONT $PID failed" 1
        sleep 1
        [ "$(app_state "$PID")" != "T" ] || die "PID $PID is still stopped." 1
        say "MarSim (PID $PID) RESUMED (state $(app_state "$PID"))."
        say "Web check now: HTTP $(http_code "http://127.0.0.1:$APP_PORT/")"
        log_event "resumed PID $PID with SIGCONT"
        ;;
esac
exit 0
