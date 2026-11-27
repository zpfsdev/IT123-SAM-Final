#!/bin/bash
# marsim-install.sh - install MarSim on a clean Ubuntu Server 24.04
#
# Purpose: Prepares a clean server and deploys MarSim on it:
#          checks the server, installs nginx and Node.js, creates the
#          marsim service account and folders, copies the application,
#          writes its private settings file, builds it, creates the SQLite
#          database, sets ownership and permissions, configures nginx, and
#          finishes by checking that MarSim answers. Prints SUCCESS or
#          FAILURE at the end.
# Authors: BSIT 4A Group 4 (MarSim): Bayoca, Capitulo, Delos Reyes, Serra
# Usage:   sudo ./marsim-install.sh [--yes] SOURCE_DIR
#          sudo ./marsim-install.sh --help
# AI-assisted

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
source "$SCRIPT_DIR/marsim-common.sh" || { echo "marsim-common.sh is missing" >&2; exit 1; }

usage() {
    cat << EOF
Usage: sudo $(basename "$0") [--yes] SOURCE_DIR

Install MarSim from SOURCE_DIR (a copy of the MarSim project folder, the one
with package.json) onto this server, then check that it answers.

Options:
  --yes    do not ask for confirmation
  --help   show this help

Example:
  sudo $(basename "$0") /home/admin/MarSim

Settings come from /etc/marsim/marsim.conf, created from marsim.conf.example
on the first run. Exit status: 0 installed and answering, 1 failure,
2 wrong usage.
EOF
}

# as_app CMD...: run a command as the marsim account with a clean environment.
# A proxy setting is passed on only if one is set (some school networks need it).
as_app() {
    setpriv --reuid="$APP_USER" --regid="$APP_USER" --init-groups \
        env -i PATH=/usr/local/bin:/usr/bin:/bin HOME="$APP_DIR" \
        ${HTTPS_PROXY:+HTTPS_PROXY=$HTTPS_PROXY} ${NO_PROXY:+NO_PROXY=$NO_PROXY} \
        ${NODE_EXTRA_CA_CERTS:+NODE_EXTRA_CA_CERTS=$NODE_EXTRA_CA_CERTS} "$@"
}

# node_ok: true when node exists and is at least NODE_MIN_VERSION
node_ok() {
    local v
    v=$(node -v 2> /dev/null) || return 1
    v=${v#v}
    [ "$(printf '%s\n%s\n' "$NODE_MIN_VERSION" "$v" | sort -V | head -n 1)" = "$NODE_MIN_VERSION" ]   # sort -V lists the lower version first
}

# ---- arguments ----------------------------------------------------------
ASSUME_YES=no
SOURCE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --help | -h) usage; exit 0 ;;
        --yes | -y) ASSUME_YES=yes ;;
        -*) usage >&2; exit 2 ;;
        *) [ -z "$SOURCE" ] || { usage >&2; exit 2; }; SOURCE=$1 ;;
    esac
    shift
done
[ -n "$SOURCE" ] || { usage >&2; exit 2; }

need_root "$SOURCE"
SOURCE=$(realpath "$SOURCE")

# ---- 1. check the server and the source folder -------------------------------
say "[1/9] Checking this server and the source folder"
for f in package.json package-lock.json scripts/start-production.js scripts/migrate.js drizzle; do
    [ -e "$SOURCE/$f" ] || die "$SOURCE does not look like the MarSim project folder (missing $f)." 1
done
. /etc/os-release   # sets ID, VERSION_ID and PRETTY_NAME
[ "$ID" = "ubuntu" ] && [ "$VERSION_ID" = "24.04" ] ||
    warn "This is $PRETTY_NAME. The toolkit was written for Ubuntu Server 24.04."
case "$(uname -m)" in
    x86_64) ARCH=x64 ;;
    aarch64) ARCH=arm64 ;;
    *) die "Unsupported processor: $(uname -m). MarSim needs a 64-bit server." 1 ;;
esac
command -v systemd-detect-virt > /dev/null &&
    say "Virtualization: $(systemd-detect-virt 2> /dev/null || echo none)"
RAM_MB=$(free -m | awk '/^Mem:/ {print $2}')
FREE_MB=$(df -Pm / | awk 'NR == 2 {print $4}')
say "Processor: $(uname -m), RAM: ${RAM_MB} MB, free disk on /: ${FREE_MB} MB"
[ "$RAM_MB" -ge 2000 ] || warn "Less than 2 GB of RAM. The build step may be slow or fail."
[ "$FREE_MB" -ge 3000 ] || die "At least 3 GB of free disk is needed (found ${FREE_MB} MB)." 1

if [ "$ASSUME_YES" = "no" ]; then
    read -r -p "Install MarSim from $SOURCE on this server? [y/N] " ANSWER
    [[ "$ANSWER" =~ ^[Yy] ]] || { say "Cancelled. Nothing was changed."; exit 1; }
fi

# ---- 2. settings file --------------------------------------------------------
say "[2/9] Settings file $CONF_FILE"
if [ ! -f "$CONF_FILE" ]; then
    install -D -m 600 -o root -g root "$SCRIPT_DIR/marsim.conf.example" "$CONF_FILE" ||
        die "Could not create $CONF_FILE" 1
    say "Created $CONF_FILE from marsim.conf.example (mode 600)."
else
    say "Keeping the existing $CONF_FILE."
fi
load_config
mkdir -p "$LOG_DIR"
INSTALL_LOG="$LOG_DIR/install.log"
echo "==== install started $(date '+%Y-%m-%d %H:%M:%S') from $SOURCE" >> "$INSTALL_LOG"

# ---- 3. packages: nginx, tools and Node.js -----------------------------------
say "[3/9] Installing nginx and other tools with apt, including python3, make and g++ for SQLite (details in $INSTALL_LOG)"
export DEBIAN_FRONTEND=noninteractive
apt-get update >> "$INSTALL_LOG" 2>&1 || warn "apt-get update failed. Using the package lists already on this server."
apt-get install -y nginx curl ca-certificates xz-utils iproute2 openssl tar gzip python3 make g++ >> "$INSTALL_LOG" 2>&1 ||
    die "apt-get install failed. See $INSTALL_LOG" 1

if node_ok; then
    say "Node.js $(node -v) is already installed."
else
    TARBALL=${NODE_TARBALL:-/tmp/node-v$NODE_VERSION-linux-$ARCH.tar.xz}
    if [ ! -f "$TARBALL" ]; then
        say "Downloading Node.js $NODE_VERSION"
        curl -fsSL -o "$TARBALL" "https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-linux-$ARCH.tar.xz" ||
            die "Could not download Node.js. Download it beforehand and set NODE_TARBALL in $CONF_FILE." 1
    fi
    tar -xJf "$TARBALL" -C /usr/local --strip-components=1 --exclude='*.md' --exclude=LICENSE ||
        die "Could not unpack $TARBALL" 1
    hash -r
    node_ok || die "Node.js is still missing or older than $NODE_MIN_VERSION." 1
    say "Installed Node.js $(node -v) in /usr/local."
fi
need_cmd node npm nginx curl ss setpriv openssl

# ---- 4. service account and folders --------------------------------------------
say "[4/9] Service account '$APP_USER' and folders"
id -u "$APP_USER" > /dev/null 2>&1 ||
    useradd --system --user-group --home-dir "$APP_DIR" --shell /usr/sbin/nologin "$APP_USER" ||
    die "Could not create the $APP_USER account." 1
install -d -o "$APP_USER" -g "$APP_USER" -m 750 "$APP_DIR"
install -d -o "$APP_USER" -g "$APP_USER" -m 700 "$DATA_DIR"
install -d -o root -g adm -m 750 "$LOG_DIR"
install -d -o root -g root -m 700 "$BACKUP_DIR"
install -d -o root -g root -m 755 "$RUN_DIR" "$MAINT_DIR"
say "$(id "$APP_USER")"

# ---- 5. copy the application (the first tar packs SOURCE, the second unpacks it) ----
say "[5/9] Copying MarSim from $SOURCE to $APP_DIR"
OLD_PID=$(app_pid) && { say "Stopping the running copy (PID $OLD_PID) first"; app_stop; }
tar -C "$SOURCE" --exclude=./node_modules --exclude=./.git --exclude=./build \
    --exclude=./.svelte-kit --exclude=./.env --exclude='./local.db*' \
    --exclude=./.test-data --exclude=./test-results -cf - . | tar -C "$APP_DIR" -xf - ||
    die "Copying the application failed." 1
say "Copied $(find "$APP_DIR" -path "$APP_DIR/node_modules" -prune -o -type f -print | wc -l) files."

# ---- 6. private settings (.env) ------------------------------------------------
say "[6/9] Application settings $APP_DIR/.env"
if [ -f "$APP_DIR/.env" ]; then
    say "Keeping the existing .env (its data key must never change)."
else
    KEY=$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=\n')   # 32 random bytes in the base64url form MarSim expects
    {
        echo "# Written by marsim-install.sh on $(date '+%Y-%m-%d'). Private: mode 600."
        [ -f "$APP_DIR/.env.example" ] &&
            grep -Ev '^(DATABASE_URL|ORIGIN|PORT|HOST|MARSIM_DATA_KEY)=' "$APP_DIR/.env.example"   # copy the other settings as they are
        echo "DATABASE_URL=$DB_FILE"
        echo "ORIGIN=$ORIGIN"
        echo "PORT=$APP_PORT"
        echo "HOST=127.0.0.1"
        echo "MARSIM_DATA_KEY=$KEY"
    } > "$APP_DIR/.env"
    say "Created .env with a new random data key."
fi
chown -R "$APP_USER:$APP_USER" "$APP_DIR"
chmod 750 "$APP_DIR"   # the copy above gives it the source folder's mode
chmod 600 "$APP_DIR/.env"

# ---- 7. build and database -----------------------------------------------------
say "[7/9] Installing packages and building MarSim (a few minutes)"
(cd "$APP_DIR" && as_app npm ci --no-audit --no-fund) >> "$INSTALL_LOG" 2>&1 ||
    die "npm ci failed. See $INSTALL_LOG" 1
(cd "$APP_DIR" && as_app npm run build) >> "$INSTALL_LOG" 2>&1 ||
    die "The build failed. See $INSTALL_LOG" 1
say "Creating or upgrading the database $DB_FILE"
(cd "$APP_DIR" && as_app node scripts/migrate.js) >> "$INSTALL_LOG" 2>&1 ||
    die "The database migration failed. See $INSTALL_LOG" 1
chmod 600 "$DB_FILE"
ls -l "$DB_FILE" "$APP_DIR/.env" | awk '{print "[marsim] " $1, $3, $4, $NF}'

# ---- 8. web server -------------------------------------------------------------
say "[8/9] Configuring nginx in front of MarSim"
maint_page_write ""
cat > "$NGINX_SITE" << EOF
# MarSim site, written by marsim-install.sh
server {
    listen $WEB_PORT default_server;
    server_name _;
    root $MAINT_DIR;

    location / {
        # Maintenance mode: marsim-maintenance.sh creates this flag file
        if (-f $FLAG_FILE) { return 503; }
        proxy_pass http://127.0.0.1:$APP_PORT;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
    error_page 503 /maintenance.html;
    location = /maintenance.html { internal; }
}
EOF
ln -sf "$NGINX_SITE" /etc/nginx/sites-enabled/marsim
rm -f /etc/nginx/sites-enabled/default   # its default_server would clash with MarSim's
nginx -t >> "$INSTALL_LOG" 2>&1 || die "nginx rejected the configuration. Run: sudo nginx -t" 1
cat > /etc/logrotate.d/marsim << EOF
$LOG_DIR/*.log {
    weekly
    rotate 8
    compress
    missingok
    notifempty
    copytruncate
}
EOF

# ---- 9. start and check ----------------------------------------------------------
say "[9/9] Starting MarSim and checking that it answers"
app_start || die "FAILURE: MarSim did not start. See $APP_LOG" 1
if nginx_running; then nginx_ctl reload > /dev/null 2>&1; else nginx_ctl start > /dev/null 2>&1; fi
CODE=$(http_code "http://127.0.0.1:$WEB_PORT/")
log_event "install from $SOURCE finished with HTTP $CODE"
if [ "$CODE" = "200" ]; then
    echo
    say "SUCCESS: MarSim is installed and answering (HTTP 200 on port $WEB_PORT, PID $(app_pid))."
    say "Open $ORIGIN in a browser. Check it any time with: sudo $SCRIPT_DIR/marsim-status.sh"
    exit 0
fi
echo
say "FAILURE: MarSim is installed but http://127.0.0.1:$WEB_PORT/ gives HTTP $CODE."
say "Check $APP_LOG and $INSTALL_LOG."
exit 1
