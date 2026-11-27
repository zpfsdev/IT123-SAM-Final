#!/bin/bash
# marsim-service.sh - start and stop MarSim and the web server in front of it
#
# Purpose: Starts MarSim and the services it depends on in the right order
#          (database check, then the Node.js app, then nginx) and stops them
#          in the reverse order (nginx, then the app). Refuses to start a
#          second copy when MarSim is already running.
# Authors: BSIT 4A Group 4 (MarSim): Bayoca, Capitulo, Delos Reyes, Serra
# Usage:   sudo ./marsim-service.sh start|stop|restart [--app-only]
#          sudo ./marsim-service.sh --help
# AI-assisted

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
source "$SCRIPT_DIR/marsim-common.sh" || { echo "marsim-common.sh is missing" >&2; exit 1; }

usage() {
    cat << EOF
Usage: sudo $(basename "$0") COMMAND [--app-only]

Start or stop MarSim and the services it depends on.

Commands:
  start       check the database, start MarSim, then start nginx
  stop        stop nginx, then stop MarSim
  restart     stop, then start
Options:
  --app-only  leave nginx alone and start or stop only MarSim
  --help      show this help

Examples:
  sudo $(basename "$0") start
  sudo $(basename "$0") stop --app-only

Exit status: 0 success, 1 failure (including "already running"), 2 wrong usage.
EOF
}

do_start() {
    local pid
    # 1. Refuse a second copy: the PID file points at a live process
    if pid=$(app_pid); then
        die "MarSim is already running (PID $pid). Refusing to start a second copy." 1
    fi
    # A PID file without a live process is left over from a crash or reboot
    [ -f "$PID_FILE" ] && { warn "Removing stale PID file $PID_FILE"; rm -f "$PID_FILE"; }

    # 2. Something else must not be holding MarSim's port
    if ss -ltnH "sport = :$APP_PORT" | grep -q .; then
        die "Port $APP_PORT is already in use by another program (see: sudo ss -ltnp)." 1
    fi

    # 3. Dependency: the database file must exist and be readable
    [ -r "$DB_FILE" ] || die "Database $DB_FILE not found. Run marsim-install.sh or restore a backup." 1
    say "Database found: $DB_FILE"

    # 4. The application itself
    say "Starting MarSim on 127.0.0.1:$APP_PORT ..."
    app_start || die "MarSim did not start. See $APP_LOG" 1
    say "MarSim is running (PID $(app_pid))."

    # 5. The web server last, so users never reach a half-started app
    if [ "$APP_ONLY" = "no" ]; then
        nginx_ctl start > /dev/null 2>&1
        nginx_running || die "nginx did not start. Check: sudo nginx -t" 1
        say "nginx is running on port $WEB_PORT."
    fi
    log_event "started MarSim (PID $(app_pid))"
    say "Done. Status: sudo $SCRIPT_DIR/marsim-status.sh"
}

do_stop() {
    local pid i
    # Reverse order: close the front door (nginx) first, then the app
    if [ "$APP_ONLY" = "no" ]; then
        if nginx_running; then
            nginx_ctl stop > /dev/null 2>&1
            for i in 1 2 3 4 5 6 7 8 9 10; do   # give nginx up to 10 s to finish requests
                nginx_running || break
                sleep 1
            done
            nginx_running && die "nginx is still running after $i seconds." 1
            say "nginx stopped."
        else
            say "nginx was not running."
        fi
    fi
    if pid=$(app_pid); then
        say "Stopping MarSim (PID $pid) ..."
        app_stop
        say "MarSim stopped."
        log_event "stopped MarSim (PID $pid)"
    else
        rm -f "$PID_FILE"
        say "MarSim was not running."
    fi
}

# ---- main -------------------------------------------------------------
case "$1" in --help | -h) usage; exit 0 ;; esac
[ $# -ge 1 ] && [ $# -le 2 ] || { usage >&2; exit 2; }   # a command, and at most --app-only

COMMAND=$1
APP_ONLY=no
if [ $# -eq 2 ]; then
    [ "$2" = "--app-only" ] || { usage >&2; exit 2; }
    APP_ONLY=yes
fi

need_root "$COMMAND"
load_config
need_cmd node curl ss setpriv nginx

case "$COMMAND" in
    start)   do_start ;;
    stop)    do_stop ;;
    restart) do_stop; do_start ;;
    *)       usage >&2; exit 2 ;;
esac
exit 0
