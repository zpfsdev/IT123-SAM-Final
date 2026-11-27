#!/bin/bash
# marsim-maintenance.sh - switch MarSim's "temporarily unavailable" page on or off
#
# Purpose: "on" makes nginx answer every request with a clear "temporarily
#          unavailable" page (HTTP 503) instead of MarSim, and "off" sends users
#          back to MarSim. The server keeps answering the whole time, which
#          is the difference from marsim-pause.sh. nginx checks for a flag
#          file on every request, so no restart or reload is needed.
# Authors: BSIT 4A Group 4 (MarSim): Bayoca, Capitulo, Delos Reyes, Serra
# Usage:   sudo ./marsim-maintenance.sh on [-m "MESSAGE"] | off | status
#          sudo ./marsim-maintenance.sh --help
# AI-assisted

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
source "$SCRIPT_DIR/marsim-common.sh" || { echo "marsim-common.sh is missing" >&2; exit 1; }

usage() {
    cat << EOF
Usage: sudo $(basename "$0") on [-m "MESSAGE"] | off | status

Switch MarSim to a "temporarily unavailable" page and back.

Commands:
  on           show the maintenance page to every user (HTTP 503)
  off          send users back to MarSim
  status       say whether maintenance mode is on
Options:
  -m MESSAGE   extra line shown on the page, for example the expected end time
  --help       show this help

Examples:
  sudo $(basename "$0") on -m "Back at 3:00 PM"
  sudo $(basename "$0") off

Exit status: 0 success, 1 failure, 2 wrong usage.
EOF
}

# ---- main -------------------------------------------------------------
MESSAGE=""
case "$1" in
    --help | -h) usage; exit 0 ;;
    on)
        if [ $# -eq 3 ] && [ "$2" = "-m" ]; then MESSAGE=$3
        elif [ $# -ne 1 ]; then usage >&2; exit 2; fi ;;
    off | status) [ $# -eq 1 ] || { usage >&2; exit 2; } ;;
    *) usage >&2; exit 2 ;;
esac

need_root "$1"
load_config
need_cmd nginx curl grep

# nginx must have MarSim's site config, which checks for the flag file
grep -q "maintenance.on" "$NGINX_SITE" 2> /dev/null ||
    die "$NGINX_SITE has no maintenance check. Run marsim-install.sh first." 1

URL="http://127.0.0.1:$WEB_PORT/"
case "$1" in
    status)
        if [ -f "$FLAG_FILE" ]; then say "Maintenance mode is ON."; else say "Maintenance mode is off."; fi
        say "Users currently get HTTP $(http_code "$URL") at $URL"
        ;;
    on)
        nginx_running || { nginx_ctl start > /dev/null 2>&1; say "Started nginx."; }
        maint_page_write "$MESSAGE"
        touch "$FLAG_FILE" || die "Could not create $FLAG_FILE" 1
        # Prove it: the server answers 503 with the maintenance text
        code=$(http_code "$URL")
        curl -s --max-time 5 "$URL" | grep -qi "temporarily unavailable" ||
            die "The maintenance page is not being served (HTTP $code). Check: sudo nginx -t" 1
        say "Maintenance mode is ON. Users get HTTP $code and the 'temporarily unavailable' page."
        [ -n "$MESSAGE" ] && say "Message shown: $MESSAGE"
        log_event "maintenance ON ${MESSAGE:+($MESSAGE)}"
        ;;
    off)
        rm -f "$FLAG_FILE" || die "Could not remove $FLAG_FILE" 1
        code=$(http_code "$URL")
        if [ "$code" = "200" ]; then
            say "Maintenance mode is off. MarSim answers again (HTTP 200)."
        else
            warn "Maintenance mode is off, but $URL gives HTTP $code. Is MarSim running? sudo $SCRIPT_DIR/marsim-status.sh"
        fi
        log_event "maintenance OFF"
        ;;
esac
exit 0
