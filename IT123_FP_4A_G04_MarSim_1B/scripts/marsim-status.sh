#!/bin/bash
# marsim-status.sh - report whether MarSim is running, its port, CPU and memory
#
# Purpose: Shows whether the MarSim process is running or paused, which port
#          it listens on, how much CPU and memory it uses, whether it answers
#          web requests, and the server's load, memory and disk. With --watch
#          it repeats the report every few seconds as a simple monitor.
# Authors: BSIT 4A Group 4 (MarSim): Bayoca, Capitulo, Delos Reyes, Serra
# Usage:   sudo ./marsim-status.sh [--watch SECONDS]
#          sudo ./marsim-status.sh --help
# AI-assisted

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
source "$SCRIPT_DIR/marsim-common.sh" || { echo "marsim-common.sh is missing" >&2; exit 1; }

usage() {
    cat << EOF
Usage: sudo $(basename "$0") [--watch SECONDS]

Report MarSim's status: process, port, CPU and memory use, web checks,
and the server's load, memory and disk space.

Options:
  --watch SECONDS  repeat the report every SECONDS seconds (Ctrl+C to stop)
  --help           show this help

Examples:
  sudo $(basename "$0")
  sudo $(basename "$0") --watch 5

Exit status: 0 running and answering, 1 not running,
             2 wrong usage, 3 running but not answering (paused or hung).
EOF
}

report() {
    local pid state port cpu mem rss etime app_code web_code result=1
    echo "MarSim status - $(date '+%Y-%m-%d %H:%M:%S') on $(hostname)"
    echo "------------------------------------------------------------"

    if pid=$(app_pid); then
        state=$(app_state "$pid")
        case "$state" in
            T) echo "Process     : PAUSED (PID $pid, stopped with SIGSTOP)" ;;
            Z) echo "Process     : ZOMBIE (PID $pid)" ;;
            *) echo "Process     : RUNNING (PID $pid)" ;;
        esac
        # The port comes from the live process, not just from the config
        port=$(ss -ltnpH | grep "pid=$pid," | awk '{print $4}' | sed 's/.*://' | sort -u | head -n 1)
        echo "Port        : ${port:-none} (listening address 127.0.0.1, config says $APP_PORT)"
        read -r cpu mem rss etime < <(ps -o %cpu=,%mem=,rss=,etime= -p "$pid")   # < <(...) feeds the ps line to read
        echo "CPU use     : ${cpu}% (average since start)"
        echo "Memory use  : ${mem}% of RAM, $((rss / 1024)) MB resident"
        echo "Uptime      : $etime"
        echo "CPU now     : $(top -b -n 1 -p "$pid" | awk -v p="$pid" '$1 == p {print $9 "% CPU, " $10 "% MEM (from top)"}')"
    else
        echo "Process     : NOT RUNNING"
        [ -f "$PID_FILE" ] && echo "              (stale PID file $PID_FILE)"
    fi

    app_code=$(http_code "http://127.0.0.1:$APP_PORT/")
    web_code=$(http_code "http://127.0.0.1:$WEB_PORT/")
    echo "App check   : HTTP $app_code from http://127.0.0.1:$APP_PORT/ (000 = no answer)"
    if nginx_running; then
        echo "nginx       : running, HTTP $web_code on port $WEB_PORT"
    else
        echo "nginx       : NOT RUNNING"
    fi
    if [ -f "$FLAG_FILE" ]; then
        echo "Maintenance : ON (users see the 'temporarily unavailable' page)"
    else
        echo "Maintenance : off"
    fi

    echo "------------------------------------------------------------"
    echo "Server load : $(cut -d ' ' -f 1-3 /proc/loadavg) (1, 5, 15 min) on $(nproc) CPU(s)"
    free -h | awk '/^Mem:/ {print "Server RAM  : " $3 " used of " $2 ", " $7 " available"}'
    df -h "$APP_DIR" | awk 'NR == 2 {print "Disk        : " $5 " used on " $6 ", " $4 " free"}'

    if [ -n "$pid" ]; then
        if [ "$app_code" = "200" ]; then result=0; else result=3; fi
    fi
    return "$result"
}

# ---- main -------------------------------------------------------------
WATCH=0
case "$1" in
    --help | -h) usage; exit 0 ;;
    --watch)
        [[ "$2" =~ ^[1-9][0-9]*$ ]] || { echo "--watch needs a number of seconds" >&2; usage >&2; exit 2; }
        WATCH=$2 ;;
    "") ;;
    *) usage >&2; exit 2 ;;
esac

need_root
load_config
need_cmd curl ss ps top free df

if [ "$WATCH" -gt 0 ]; then
    while true; do
        clear 2> /dev/null   # wipe the screen between reports
        report
        echo
        echo "Refreshing every $WATCH s. Press Ctrl+C to stop."
        sleep "$WATCH"
    done
fi
report
exit $?
