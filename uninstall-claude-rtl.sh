#!/usr/bin/env bash
# uninstall-claude-rtl.sh
# Restores Claude Desktop from the most recent RTL patch backup.

set -euo pipefail

APP_PATH="${1:-/Applications/Claude.app}"
RESOURCES="$APP_PATH/Contents/Resources"
ASAR="$RESOURCES/app.asar"

BACKUP_ROOT="$HOME/Library/Application Support/ClaudeRTL/backups"
LATEST_LINK="$BACKUP_ROOT/latest"

if [ -t 1 ]; then
    C_INFO=$'\033[36m'; C_OK=$'\033[32m'; C_ERR=$'\033[31m'; C_RESET=$'\033[0m'
else
    C_INFO=""; C_OK=""; C_ERR=""; C_RESET=""
fi

log_info() { printf '%s[claude-rtl]%s %s\n' "$C_INFO" "$C_RESET" "$1"; }
log_ok()   { printf '%s[claude-rtl]%s %s\n' "$C_OK"   "$C_RESET" "$1"; }
log_err()  { printf '%s[claude-rtl]%s %s\n' "$C_ERR"  "$C_RESET" "$1" >&2; }

# Determine which backup to restore
BACKUP_DIR="${2:-}"
if [ -z "$BACKUP_DIR" ]; then
    [ -f "$LATEST_LINK" ] || {
        log_err "No latest backup pointer at: $LATEST_LINK"
        log_err "Pass a backup directory explicitly: $0 [app-path] <backup-dir>"
        exit 1
    }
    BACKUP_DIR="$(cat "$LATEST_LINK")"
fi

[ -d "$BACKUP_DIR" ]              || { log_err "Backup dir not found: $BACKUP_DIR"; exit 1; }
[ -f "$BACKUP_DIR/app.asar" ]     || { log_err "Backup app.asar missing in: $BACKUP_DIR"; exit 1; }
[ -d "$APP_PATH" ]                || { log_err "Claude.app not found at: $APP_PATH"; exit 1; }

log_info "Restoring from: $BACKUP_DIR"

# Pre-warm sudo
sudo -v

# Stop Claude
osascript -e 'tell application "Claude" to quit' 2>/dev/null || true
pkill -x "Claude" 2>/dev/null || true
sleep 1

# Restore app.asar
sudo cp "$BACKUP_DIR/app.asar" "$ASAR"

# Restore app.asar.unpacked if backed up
if [ -d "$BACKUP_DIR/app.asar.unpacked" ]; then
    sudo rm -rf "$RESOURCES/app.asar.unpacked"
    sudo cp -R "$BACKUP_DIR/app.asar.unpacked" "$RESOURCES/app.asar.unpacked"
fi

# Restore Info.plist files
while IFS= read -r -d '' backup_plist; do
    rel="${backup_plist#"$BACKUP_DIR"/}"
    dest="$APP_PATH/$rel"
    if [ -f "$dest" ]; then
        sudo cp "$backup_plist" "$dest"
        log_info "  Restored: $rel"
    fi
done < <(find "$BACKUP_DIR" -name "Info.plist" -print0)

# Re-sign
sudo codesign --force --deep --sign - "$APP_PATH" 2>/dev/null || true

log_ok "Restored Claude Desktop from backup."
log_info "You can now launch Claude normally."
