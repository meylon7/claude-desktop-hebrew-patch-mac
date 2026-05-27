#!/usr/bin/env bash
# install-claude-rtl.sh
# Patches Claude Desktop on macOS to fix Hebrew/Arabic RTL rendering.
#
# How it works:
#   1. Backs up app.asar + every Info.plist
#   2. Unpacks app.asar with cached @electron/asar
#   3. Injects rtl-patch.js into the renderer bundle(s)
#   4. Repacks the asar, updates ElectronAsarIntegrity hashes
#   5. Re-signs the app with an ad-hoc signature
#   6. Launches Claude and verifies it stayed open
#   7. Auto-restores backup on any failure
#
# Re-run after every Claude Desktop update.

set -euo pipefail

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

APP_PATH="${1:-/Applications/Claude.app}"
RESOURCES="$APP_PATH/Contents/Resources"
ASAR="$RESOURCES/app.asar"

PATCH_FILE="${PATCH_FILE:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/rtl-patch.js}"

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_ROOT="$HOME/Library/Application Support/ClaudeRTL/backups"
BACKUP_DIR="$BACKUP_ROOT/$STAMP"
LATEST_LINK="$BACKUP_ROOT/latest"

CACHE_DIR="$HOME/Library/Application Support/ClaudeRTL/asar-tool"
ASAR_VERSION="4.2.0"

WORK_DIR=""

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------

if [ -t 1 ]; then
    C_INFO=$'\033[36m'; C_OK=$'\033[32m'; C_WARN=$'\033[33m'; C_ERR=$'\033[31m'; C_RESET=$'\033[0m'
else
    C_INFO=""; C_OK=""; C_WARN=""; C_ERR=""; C_RESET=""
fi

log_info() { printf '%s[claude-rtl]%s %s\n' "$C_INFO" "$C_RESET" "$1"; }
log_ok()   { printf '%s[claude-rtl]%s %s\n' "$C_OK"   "$C_RESET" "$1"; }
log_warn() { printf '%s[claude-rtl]%s %s\n' "$C_WARN" "$C_RESET" "$1" >&2; }
log_err()  { printf '%s[claude-rtl]%s %s\n' "$C_ERR"  "$C_RESET" "$1" >&2; }

fail() {
    log_err "$1"
    exit 1
}

# ---------------------------------------------------------------------------
# Cleanup + rollback handling
# ---------------------------------------------------------------------------

ROLLBACK_NEEDED=0

cleanup() {
    local exit_code=$?
    if [ -n "$WORK_DIR" ] && [ -d "$WORK_DIR" ]; then
        rm -rf "$WORK_DIR"
    fi
    if [ "$ROLLBACK_NEEDED" -eq 1 ] && [ "$exit_code" -ne 0 ]; then
        log_warn "Rolling back due to failure..."
        rollback || log_err "Rollback also failed. Backup is at: $BACKUP_DIR"
    fi
    exit $exit_code
}
trap cleanup EXIT INT TERM

rollback() {
    if [ ! -f "$BACKUP_DIR/app.asar" ]; then
        log_err "No backup app.asar found at $BACKUP_DIR/app.asar"
        return 1
    fi
    log_info "Restoring app.asar from $BACKUP_DIR"
    sudo cp "$BACKUP_DIR/app.asar" "$ASAR"

    while IFS= read -r -d '' backup_plist; do
        local rel="${backup_plist#"$BACKUP_DIR"/}"
        local dest="$APP_PATH/$rel"
        [ -f "$dest" ] && sudo cp "$backup_plist" "$dest"
    done < <(find "$BACKUP_DIR" -name "Info.plist" -print0)

    sudo codesign --force --deep --sign - "$APP_PATH" 2>/dev/null || true
    log_ok "Rollback complete."
}

# ---------------------------------------------------------------------------
# Preflight
# ---------------------------------------------------------------------------

[ -f "$PATCH_FILE" ] || fail "Patch file not found: $PATCH_FILE"
[ -d "$APP_PATH" ]   || fail "Claude.app not found at: $APP_PATH"
[ -f "$ASAR" ]       || fail "app.asar not found at: $ASAR"

# Tool check
for cmd in node npm npx codesign osascript; do
    command -v "$cmd" >/dev/null 2>&1 || fail "$cmd is required but not found in PATH"
done

if [ ! -x "/usr/libexec/PlistBuddy" ]; then
    fail "PlistBuddy not found (expected at /usr/libexec/PlistBuddy)"
fi

log_info "Claude Desktop: $APP_PATH"
log_info "Node.js: $(node --version)"

# Pre-warm sudo so the user enters their password once, up front
log_info "Requesting sudo access..."
sudo -v
# Keep sudo session alive in the background
( while true; do sudo -n true; sleep 60; kill -0 "$$" 2>/dev/null || exit; done ) &
SUDO_KEEPALIVE_PID=$!
trap 'kill $SUDO_KEEPALIVE_PID 2>/dev/null || true; cleanup' EXIT INT TERM

# ---------------------------------------------------------------------------
# Quit Claude
# ---------------------------------------------------------------------------

log_info "Stopping Claude..."
osascript -e 'tell application "Claude" to quit' 2>/dev/null || true
pkill -x "Claude" 2>/dev/null || true

# Wait up to 5s for actual termination
for _ in $(seq 1 10); do
    if ! pgrep -x "Claude" >/dev/null 2>&1; then
        break
    fi
    sleep 0.5
done

if pgrep -x "Claude" >/dev/null 2>&1; then
    log_warn "Claude is still running after 5s. Forcing kill..."
    pkill -9 -x "Claude" 2>/dev/null || true
    sleep 1
fi

# ---------------------------------------------------------------------------
# Backup
# ---------------------------------------------------------------------------

log_info "Creating backup at: $BACKUP_DIR"
mkdir -p "$BACKUP_DIR"
sudo cp "$ASAR" "$BACKUP_DIR/app.asar"
sudo chown "$(id -u):$(id -g)" "$BACKUP_DIR/app.asar"

while IFS= read -r -d '' plist; do
    rel="${plist#"$APP_PATH"/}"
    mkdir -p "$BACKUP_DIR/$(dirname "$rel")"
    sudo cp "$plist" "$BACKUP_DIR/$rel"
    sudo chown "$(id -u):$(id -g)" "$BACKUP_DIR/$rel"
done < <(find "$APP_PATH" -name "Info.plist" -print0)

# Also back up app.asar.unpacked if it exists
if [ -d "$RESOURCES/app.asar.unpacked" ]; then
    log_info "Backing up app.asar.unpacked..."
    sudo cp -R "$RESOURCES/app.asar.unpacked" "$BACKUP_DIR/app.asar.unpacked"
    sudo chown -R "$(id -u):$(id -g)" "$BACKUP_DIR/app.asar.unpacked"
fi

echo "$BACKUP_DIR" > "$LATEST_LINK"
ROLLBACK_NEEDED=1

# ---------------------------------------------------------------------------
# Set up cached @electron/asar
# ---------------------------------------------------------------------------

if [ ! -x "$CACHE_DIR/node_modules/.bin/asar" ]; then
    log_info "Installing @electron/asar@$ASAR_VERSION (one-time setup, cached for future runs)..."
    mkdir -p "$CACHE_DIR"
    (
        cd "$CACHE_DIR"
        npm init -y >/dev/null 2>&1
        # --ignore-scripts: defense against malicious lifecycle hooks
        # --no-audit/--no-fund: less noise
        npm install "@electron/asar@$ASAR_VERSION" --ignore-scripts --no-audit --no-fund >/dev/null 2>&1
    ) || fail "Failed to install @electron/asar"
else
    log_info "Using cached @electron/asar"
fi

ASAR_BIN="$CACHE_DIR/node_modules/.bin/asar"
[ -x "$ASAR_BIN" ] || fail "asar binary not executable after install"

# ---------------------------------------------------------------------------
# Workdir
# ---------------------------------------------------------------------------

WORK_DIR="$(mktemp -d -t claude-rtl.XXXXXX)"
UNPACKED="$WORK_DIR/app"
NEW_ASAR="$WORK_DIR/app.asar"

# ---------------------------------------------------------------------------
# Extract
# ---------------------------------------------------------------------------

log_info "Extracting app.asar..."
"$ASAR_BIN" extract "$ASAR" "$UNPACKED"

# ---------------------------------------------------------------------------
# Find injection targets
# ---------------------------------------------------------------------------

log_info "Locating renderer JS bundle(s)..."

TARGETS=()

if [ -f "$UNPACKED/.vite/build/mainView.js" ]; then
    TARGETS+=("$UNPACKED/.vite/build/mainView.js")
fi

if [ -d "$UNPACKED/.vite/renderer/main_window" ]; then
    while IFS= read -r jsfile; do
        TARGETS+=("$jsfile")
    done < <(
        find "$UNPACKED/.vite/renderer/main_window" -type f -name "*.js" 2>/dev/null \
            | grep -E 'MainWindowPage|main|index' \
            | head -n 5
    )
fi

if [ "${#TARGETS[@]}" -eq 0 ]; then
    # Fallback: large bundles in .vite
    if [ -d "$UNPACKED/.vite" ]; then
        while IFS= read -r jsfile; do
            size=$(stat -f%z "$jsfile" 2>/dev/null || echo 0)
            if [ "$size" -gt 51200 ]; then
                TARGETS+=("$jsfile")
                [ "${#TARGETS[@]}" -ge 3 ] && break
            fi
        done < <(find "$UNPACKED/.vite" -type f -name "*.js" 2>/dev/null)
    fi
fi

if [ "${#TARGETS[@]}" -eq 0 ]; then
    fail "No JavaScript injection targets found inside app.asar"
fi

log_info "Targets (${#TARGETS[@]}):"
for t in "${TARGETS[@]}"; do
    log_info "  - ${t#"$UNPACKED"/}"
done

# ---------------------------------------------------------------------------
# Inject
# ---------------------------------------------------------------------------

MARKER="CLAUDE_RTL_HEBREW_PATCH_START"
PATCHED=0
for jsfile in "${TARGETS[@]}"; do
    if grep -q "$MARKER" "$jsfile"; then
        log_warn "Already patched: ${jsfile#"$UNPACKED"/}"
        continue
    fi
    tmp="$WORK_DIR/tmp-inject"
    cat "$PATCH_FILE" "$jsfile" > "$tmp"
    mv "$tmp" "$jsfile"
    # Verify the marker is now present (sanity)
    if ! grep -q "$MARKER" "$jsfile"; then
        fail "Injection verification failed for $jsfile"
    fi
    log_info "Patched: ${jsfile#"$UNPACKED"/}"
    PATCHED=$((PATCHED + 1))
done

if [ "$PATCHED" -eq 0 ]; then
    log_warn "No new patches applied (all targets were already patched). Continuing anyway."
fi

# ---------------------------------------------------------------------------
# Repack
# ---------------------------------------------------------------------------

log_info "Repacking app.asar..."
"$ASAR_BIN" pack "$UNPACKED" "$NEW_ASAR" --unpack '{*.node,spawn-helper}'

# ---------------------------------------------------------------------------
# Compute old and new ASAR header hashes
# ---------------------------------------------------------------------------

log_info "Computing ASAR header hashes..."

# Use a small ESM script — @electron/asar 4.x is ESM-only.
# Path is passed via argv (handles paths with quotes/special chars correctly).
HASH_SCRIPT="$WORK_DIR/hash-asar.mjs"
cat > "$HASH_SCRIPT" <<'NODE_EOF'
import { createHash } from 'crypto';
import { pathToFileURL } from 'url';
const modPath = process.env.ASAR_MODULE_PATH + '/lib/asar.js';
const asar = await import(pathToFileURL(modPath).href);
const raw = asar.getRawHeader(process.argv[2]);
const header = raw.headerString || raw.header;
process.stdout.write(createHash('sha256').update(header).digest('hex'));
NODE_EOF

hash_asar() {
    ASAR_MODULE_PATH="$CACHE_DIR/node_modules/@electron/asar" \
        node "$HASH_SCRIPT" "$1"
}

OLD_HASH="$(hash_asar "$ASAR")"
NEW_HASH="$(hash_asar "$NEW_ASAR")"

[ -n "$OLD_HASH" ] || fail "Failed to compute old ASAR hash"
[ -n "$NEW_HASH" ] || fail "Failed to compute new ASAR hash"

log_info "Old hash: ${OLD_HASH:0:16}..."
log_info "New hash: ${NEW_HASH:0:16}..."

# ---------------------------------------------------------------------------
# Install patched asar
# ---------------------------------------------------------------------------

log_info "Installing patched app.asar..."
sudo cp "$NEW_ASAR" "$ASAR"

# If --unpack created a new app.asar.unpacked, merge it in
WORK_UNPACKED="$NEW_ASAR.unpacked"
if [ -d "$WORK_UNPACKED" ]; then
    log_info "Syncing app.asar.unpacked..."
    sudo rm -rf "$RESOURCES/app.asar.unpacked"
    sudo cp -R "$WORK_UNPACKED" "$RESOURCES/app.asar.unpacked"
fi

# ---------------------------------------------------------------------------
# Update ElectronAsarIntegrity in every Info.plist
# ---------------------------------------------------------------------------

log_info "Updating ElectronAsarIntegrity hashes..."

UPDATED=0
while IFS= read -r -d '' plist; do
    if sudo /usr/libexec/PlistBuddy -c "Print :ElectronAsarIntegrity:Resources/app.asar:hash" "$plist" >/dev/null 2>&1; then
        sudo /usr/libexec/PlistBuddy -c "Set :ElectronAsarIntegrity:Resources/app.asar:hash $NEW_HASH" "$plist"
        log_info "  Updated: ${plist#"$APP_PATH"/}"
        UPDATED=$((UPDATED + 1))
    elif sudo grep -q "$OLD_HASH" "$plist" 2>/dev/null; then
        # Some plists store the hash in binary form — fall back to byte replace
        sudo /usr/bin/perl -0pi -e "s/\Q$OLD_HASH\E/$NEW_HASH/g" "$plist"
        log_info "  Updated (via replace): ${plist#"$APP_PATH"/}"
        UPDATED=$((UPDATED + 1))
    fi
done < <(find "$APP_PATH" -name "Info.plist" -print0)

if [ "$UPDATED" -eq 0 ]; then
    log_warn "No Info.plist files contained ElectronAsarIntegrity to update."
    log_warn "If Claude fails to launch with an integrity error, this is why."
fi

# ---------------------------------------------------------------------------
# Re-sign
# ---------------------------------------------------------------------------

log_info "Re-signing app with ad-hoc signature..."
sudo codesign --force --deep --sign - "$APP_PATH"

# Verify the signature is at least syntactically valid (not Anthropic's, but valid)
if ! codesign -v "$APP_PATH" 2>/dev/null; then
    log_warn "Signature verification reported issues (this is usually fine for ad-hoc signing)."
fi

# Remove any quarantine attributes that might block launch
sudo xattr -dr com.apple.quarantine "$APP_PATH" 2>/dev/null || true

# ---------------------------------------------------------------------------
# Launch test
# ---------------------------------------------------------------------------

log_info "Launching Claude to verify..."
open -a Claude

# Wait up to 12s for Claude to be running
launched=0
for _ in $(seq 1 24); do
    if pgrep -x "Claude" >/dev/null 2>&1; then
        launched=1
        break
    fi
    sleep 0.5
done

if [ "$launched" -ne 1 ]; then
    log_err "Claude did not launch within 12 seconds."
    fail "Launch verification failed."
fi

# Give it a few more seconds to stay alive
sleep 4

if ! pgrep -x "Claude" >/dev/null 2>&1; then
    log_err "Claude crashed shortly after launch."
    fail "Launch verification failed (process died)."
fi

ROLLBACK_NEEDED=0

# ---------------------------------------------------------------------------
# Done
# ---------------------------------------------------------------------------

cat <<EOF

${C_OK}===========================================================${C_RESET}
${C_OK}  Claude Desktop RTL patch applied successfully.${C_RESET}
${C_OK}===========================================================${C_RESET}

  Backup:  $BACKUP_DIR
  Revert:  ./uninstall-claude-rtl.sh

  ${C_WARN}Re-run this script after every Claude Desktop update.${C_RESET}

EOF
