#!/bin/bash
# marsim-common.sh - shared settings and functions for the MarSim toolkit
#
# Purpose: every marsim-*.sh script loads this file with "source" so the
#          same checks and helpers are written only once. It is not run
#          on its own.
# Authors: BSIT 4A Group 4 (MarSim): Bayoca, Capitulo, Delos Reyes, Serra
# Usage:   source "$SCRIPT_DIR/marsim-common.sh"
# AI-assisted

CONF_FILE="${MARSIM_CONF:-/etc/marsim/marsim.conf}"

# ---- messages ---------------------------------------------------------
say()  { echo "[marsim] $*"; }
warn() { echo "[marsim] WARNING: $*" >&2; }

# log_event TEXT: add a dated line to the toolkit log, if it exists yet
log_event() {
    [ -n "$LOG_DIR" ] && [ -d "$LOG_DIR" ] &&
        echo "$(date '+%Y-%m-%d %H:%M:%S') $(basename "$0"): $*" >> "$LOG_DIR/toolkit.log"
}

# die TEXT [CODE]: print an error, log it and stop with a non-zero status
die() {
    echo "[marsim] ERROR: $1" >&2
    log_event "ERROR $1"
    exit "${2:-1}"
}

# ---- checks -------------------------------------------------------------
need_root() {
    [ "$(id -u)" -eq 0 ] || die "This needs root. Run it with sudo, for example: sudo $0 ${1:-}" 1
}

need_cmd() {
    local c
    for c in "$@"; do
        command -v "$c" > /dev/null 2>&1 || die "Required command not found: $c" 1
    done
}

# load_config: read /etc/marsim/marsim.conf and set the derived paths
load_config() {
    [ -r "$CONF_FILE" ] || die "Config file $CONF_FILE not found. Run marsim-install.sh first." 1
    local mode
    mode=$(stat -c '%a' "$CONF_FILE")
    [ "$mode" = "600" ] || warn "$CONF_FILE has mode $mode. It should be 600 (sudo chmod 600 $CONF_FILE)"
    # shellcheck source=/dev/null
    source "$CONF_FILE"
    PID_FILE="$RUN_DIR/marsim.pid"
    APP_LOG="$LOG_DIR/marsim.log"
    FLAG_FILE="$MAINT_DIR/maintenance.on"
    NGINX_SITE=/etc/nginx/sites-available/marsim
}

# ---- the application process -------------------------------------------
# app_pid: print MarSim's PID and return 0 if it is running, else return 1
app_pid() {
    local pid
    [ -f "$PID_FILE" ] || return 1
    pid=$(cat "$PID_FILE")
    [[ "$pid" =~ ^[0-9]+$ ]] || return 1
    kill -0 "$pid" 2> /dev/null || return 1
    echo "$pid"
}

# app_state PID: R or S = running, T = stopped by a signal (paused), Z = zombie
app_state() {
    ps -o stat= -p "$1" 2> /dev/null | cut -c1
}

# http_code URL: print the HTTP status code, or 000 when nothing answers
http_code() {
    curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$1"
}

# app_start: start Node.js as the marsim user and wait until it answers
app_start() {
    local pid node_bin waited=0
    node_bin=$(command -v node) || die "Node.js is not installed. Run marsim-install.sh." 1
    [ -f "$APP_DIR/build/index.js" ] || die "No build found in $APP_DIR/build. Run marsim-install.sh." 1
    [ -f "$DB_FILE" ] || die "Database $DB_FILE is missing. Run marsim-install.sh or restore a backup." 1

    mkdir -p "$RUN_DIR"
    cd "$APP_DIR" || die "Cannot enter $APP_DIR" 1
    # setpriv drops root and runs node as $APP_USER in the same process,
    # so $! is the PID of node itself (needed by the pause script).
    nohup setpriv --reuid="$APP_USER" --regid="$APP_USER" --init-groups \
        env -i PATH=/usr/local/bin:/usr/bin:/bin HOME="$APP_DIR" NODE_ENV=production \
        "$node_bin" scripts/start-production.js >> "$APP_LOG" 2>&1 &
    pid=$!
    echo "$pid" > "$PID_FILE"
    cd - > /dev/null || true

    while [ "$waited" -lt "$START_TIMEOUT" ]; do
        if ! kill -0 "$pid" 2> /dev/null; then
            rm -f "$PID_FILE"
            warn "MarSim exited during start-up. Last lines of $APP_LOG:"
            tail -n 5 "$APP_LOG" >&2
            return 1
        fi
        [ "$(http_code "http://127.0.0.1:$APP_PORT/")" = "200" ] && return 0
        sleep 1
        waited=$((waited + 1))
    done
    warn "MarSim (PID $pid) did not answer within $START_TIMEOUT seconds."
    return 1
}

# app_stop: ask MarSim to stop (TERM), and force it (KILL) only if it hangs
app_stop() {
    local pid i
    pid=$(app_pid) || { rm -f "$PID_FILE"; return 0; }
    kill -CONT "$pid" 2> /dev/null   # a paused process cannot act on TERM
    kill -TERM "$pid"
    for i in $(seq 1 15); do
        kill -0 "$pid" 2> /dev/null || break
        sleep 1
    done
    if kill -0 "$pid" 2> /dev/null; then
        warn "MarSim (PID $pid) ignored TERM for 15 seconds. Sending KILL."
        kill -KILL "$pid"
    fi
    rm -f "$PID_FILE"
}

# ---- maintenance page ----------------------------------------------------
# maint_page_write [MESSAGE]: (re)write the page nginx shows during maintenance
maint_page_write() {
    local msg="$1"
    msg=${msg//&/&amp;}; msg=${msg//</&lt;}; msg=${msg//>/&gt;}   # make the text safe for HTML
    cat > "$MAINT_DIR/maintenance.html" << EOF
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>MarSim is temporarily unavailable</title>
<style>
 body { font-family: system-ui, sans-serif; background: #0b1f3a; color: #f2f5f9;
        display: grid; place-items: center; min-height: 100vh; margin: 0; }
 main { max-width: 34rem; padding: 2rem; text-align: center; }
 h1 { font-size: 1.6rem; }
</style>
</head>
<body>
<main>
<h1>MarSim is temporarily unavailable</h1>
<p>The simulator is down for maintenance. Your saved progress is safe.</p>
<p>${msg:-Please try again in a few minutes.}</p>
</main>
</body>
</html>
EOF
    chmod 644 "$MAINT_DIR/maintenance.html"
}

# ---- nginx, the web server in front of MarSim ----------------------------
# Uses systemctl on a normal server, or the nginx command itself when
# systemd is not running (for example inside a container).
nginx_running() { pgrep -x nginx > /dev/null; }

nginx_ctl() {
    if [ -d /run/systemd/system ]; then
        systemctl "$1" nginx
    else
        case "$1" in
            start)  nginx_running || nginx ;;
            stop)   nginx_running && nginx -s quit ;;
            reload) nginx_running && nginx -s reload || nginx ;;   # reload if running, else start
        esac
    fi
}
