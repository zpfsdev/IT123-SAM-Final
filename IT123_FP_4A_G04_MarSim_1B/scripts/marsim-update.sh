#!/bin/bash
# marsim-update.sh - back up MarSim, apply an update, and check that it still works
#
# Purpose: 1) checks the update package and the free disk space,
#          2) shows the maintenance page and stops MarSim,
#          3) backs up the application and database into a dated .tar.gz
#             and verifies the archive,
#          4) unpacks the update and runs any new database migrations,
#          5) starts MarSim and checks that it answers.
#          If the check fails it stops, leaves the maintenance page up and
#          prints the exact command to restore the backup by hand. It does
#          not roll back by itself.
# Authors: BSIT 4A Group 4 (MarSim): Bayoca, Capitulo, Delos Reyes, Serra
# Usage:   sudo ./marsim-update.sh UPDATE.tar.gz
#          sudo ./marsim-update.sh --help
# AI-assisted

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
source "$SCRIPT_DIR/marsim-common.sh" || { echo "marsim-common.sh is missing" >&2; exit 1; }

usage() {
    cat << EOF
Usage: sudo $(basename "$0") UPDATE.tar.gz

Back up MarSim, apply an update package, then check MarSim still works.

An update package is a .tar.gz of files to place inside the application
folder. It must contain build/index.js (a new "npm run build" output) and may
contain drizzle/ (new database migrations), static/ and scripts/.

Options:
  --help   show this help

Example:
  cd ~/MarSim && npm run build && tar -czf ~/marsim-update.tar.gz build drizzle
  sudo $(basename "$0") ~/marsim-update.tar.gz

Exit status: 0 update applied and MarSim answers, 1 update failed (restore
command printed), 2 wrong usage, 3 refused before any change (bad package,
not enough disk space).
EOF
}

fail_after_change() {
    # Called when MarSim does not work after the update was applied
    local report="$BACKUP_DIR/update-failure-$STAMP.txt"
    app_stop
    {
        echo "MarSim update failed at $(date '+%Y-%m-%d %H:%M:%S')"
        echo "Package: $PACKAGE"
        echo "Backup:  $BACKUP"
        echo "Error lines from the application log:"
        tail -n 60 "$APP_LOG" | grep -Ei 'error|fail|exception|cannot|not found'
    } > "$report"
    echo
    echo "=================================================================="
    echo " UPDATE FAILED: $1"
    echo " MarSim is stopped and users see the maintenance page."
    echo
    echo " Restore the backup by hand with this exact command:"
    echo
    echo "   sudo tar -xzf $BACKUP -C / && sudo $SCRIPT_DIR/marsim-service.sh start --app-only && sudo $SCRIPT_DIR/marsim-maintenance.sh off"
    echo
    echo " Details saved in $report"
    echo "=================================================================="
    log_event "UPDATE FAILED ($1), backup $BACKUP"
    exit 1
}

# ---- main -------------------------------------------------------------
case "$1" in
    --help | -h) usage; exit 0 ;;
    "") usage >&2; exit 2 ;;
esac
[ $# -eq 1 ] || { usage >&2; exit 2; }
PACKAGE=$(realpath "$1")

need_root "$1"
load_config
need_cmd tar gzip df du curl setpriv node

# ---- 1. checks before changing anything ----------------------------------
say "[1/5] Checking the update package and disk space"
[ -f "$PACKAGE" ] || die "Update file not found: $PACKAGE" 3
tar -tzf "$PACKAGE" > /tmp/marsim-update-list.$$ 2> /dev/null ||
    die "$PACKAGE is not a readable .tar.gz archive." 3
grep -Eq '^(\./)?build/index\.js$' /tmp/marsim-update-list.$$ ||
    { rm -f /tmp/marsim-update-list.$$; die "$PACKAGE has no build/index.js, so it is not a MarSim update." 3; }
FILES=$(wc -l < /tmp/marsim-update-list.$$)
HAS_MIGRATIONS=no
grep -Eq '^(\./)?drizzle/.+\.sql$' /tmp/marsim-update-list.$$ && HAS_MIGRATIONS=yes
rm -f /tmp/marsim-update-list.$$
say "Package OK: $FILES entries, new migrations: $HAS_MIGRATIONS"

[ -d "$APP_DIR/build" ] || die "MarSim is not installed in $APP_DIR. Run marsim-install.sh first." 3
mkdir -p "$BACKUP_DIR" && chmod 700 "$BACKUP_DIR"
NEED_KB=$(du -sk --exclude=node_modules --exclude=.npm --exclude=.cache "$APP_DIR" "$DB_FILE" | awk '{sum += $1} END {print sum}')
FREE_KB=$(df -Pk "$BACKUP_DIR" | awk 'NR == 2 {print $4}')
say "Backup needs about $((NEED_KB / 1024)) MB; $((FREE_KB / 1024)) MB free in $BACKUP_DIR"
[ "$FREE_KB" -gt $((NEED_KB * 2)) ] || die "Not enough free disk space for a safe backup." 3

# ---- 2. maintenance page on, app off --------------------------------------
say "[2/5] Showing the maintenance page and stopping MarSim"
touch "$FLAG_FILE"
OLD_PID=$(app_pid) && say "Stopping MarSim (PID $OLD_PID)"
app_stop

# ---- 3. backup and verify --------------------------------------------------
STAMP=$(date '+%Y%m%d-%H%M%S')
BACKUP="$BACKUP_DIR/marsim-backup-$STAMP.tar.gz"
say "[3/5] Backing up $APP_DIR and $DB_FILE"
# tar runs from / (-C /), so paths lose their leading / (${APP_DIR#/}). Left out:
# node_modules, .npm and .cache (an update does not change them) and .env, which
# holds the data key (MarSim's docs say to keep the key out of backups).
tar -czf "$BACKUP" -C / --exclude="${APP_DIR#/}/node_modules" --exclude="${APP_DIR#/}/.env" --exclude="${APP_DIR#/}/.npm" --exclude="${APP_DIR#/}/.cache" \
    "${APP_DIR#/}" "${DB_FILE#/}" ||
    die "Backup failed, so nothing was changed. MarSim is stopped. Start it with marsim-service.sh start" 1
chmod 600 "$BACKUP"
gzip -t "$BACKUP" && tar -tzf "$BACKUP" | grep -q "build/index.js$" ||
    die "The backup $BACKUP failed its check, so nothing was changed. MarSim is stopped." 1
say "Backup verified: $BACKUP ($(du -h "$BACKUP" | cut -f1))"

# ---- 4. apply the update ---------------------------------------------------
say "[4/5] Applying $PACKAGE"
tar -xzf "$PACKAGE" -C "$APP_DIR" --no-same-owner || fail_after_change "the package could not be unpacked"
chown -R "$APP_USER:$APP_USER" "$APP_DIR"   # new files belong to the app account
if [ "$HAS_MIGRATIONS" = "yes" ]; then
    say "Running database migrations"
    (cd "$APP_DIR" && setpriv --reuid="$APP_USER" --regid="$APP_USER" --init-groups \
        env HOME="$APP_DIR" node scripts/migrate.js >> "$APP_LOG" 2>&1) ||
        fail_after_change "the database migration failed"
fi

# ---- 5. start and check ----------------------------------------------------
say "[5/5] Starting MarSim and checking that it answers"
app_start || fail_after_change "MarSim did not answer after the update"
rm -f "$FLAG_FILE"
CODE=$(http_code "http://127.0.0.1:$WEB_PORT/")
[ "$CODE" = "200" ] || fail_after_change "MarSim started but the web server gives HTTP $CODE"

say "UPDATE OK. MarSim (PID $(app_pid)) answers with HTTP $CODE."
say "Backup kept at $BACKUP"
log_event "update applied from $PACKAGE, backup $BACKUP"
exit 0
