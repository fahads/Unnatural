#!/usr/bin/env bash
# Build Unnatural and install it into ~/Applications/Unnatural.app.
# No sudo required. Builds and verifies before touching any existing
# installation; a previous installation is kept as a backup until the
# replacement is verified and the launch request succeeds, and restored
# if anything fails. A backup that cannot be restored is never deleted
# by cleanup: its exact path is printed to stderr instead.
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="Unnatural"
BUNDLE_ID="io.github.fahads.Unnatural"
DEST="$HOME/Applications/${APP_NAME}.app"
BUILT="build/${APP_NAME}.app"
EXPECTED_EXE="$DEST/Contents/MacOS/${APP_NAME}"

# External commands (overridable only for automated tests; defaults are
# the real macOS tools).
BUILD_CMD="${UNNATURAL_BUILD_COMMAND:-./build.sh}"
OPEN_CMD="${UNNATURAL_OPEN_COMMAND:-open}"
PS_CMD="${UNNATURAL_PS_COMMAND:-ps}"
PLUTIL_CMD="${UNNATURAL_PLUTIL:-plutil}"
PLISTBUDDY_CMD="${UNNATURAL_PLISTBUDDY:-/usr/libexec/PlistBuddy}"
CODESIGN_CMD="${UNNATURAL_CODESIGN:-codesign}"
FIND_CMD="${UNNATURAL_FIND:-find}"

fail() { echo "error: $*" >&2; exit "${2:-1}"; }

# --- Bundle verification -------------------------------------------------
# Every check explicitly returns nonzero immediately on failure. Correctness
# does not rely on `set -e` (errexit is suppressed inside functions called
# from conditional expressions).
verify_bundle() {
    local bundle="$1"
    local plist="$1/Contents/Info.plist"
    local id exe
    if [[ ! -d "$bundle" ]]; then
        echo "error: bundle not found: $bundle" >&2; return 1
    fi
    if [[ -L "$bundle" ]]; then
        echo "error: bundle is a symbolic link: $bundle" >&2; return 1
    fi
    if [[ ! -x "$bundle/Contents/MacOS/${APP_NAME}" ]]; then
        echo "error: executable missing or not executable in $bundle" >&2; return 1
    fi
    if [[ ! -s "$bundle/Contents/Resources/${APP_NAME}.icns" ]]; then
        echo "error: icon missing or empty in $bundle" >&2; return 1
    fi
    if [[ ! -f "$plist" || -L "$plist" ]]; then
        echo "error: Info.plist missing in $bundle" >&2; return 1
    fi
    if ! "$PLUTIL_CMD" -lint "$plist" >/dev/null 2>&1; then
        echo "error: invalid Info.plist in $bundle" >&2; return 1
    fi
    if ! id="$("$PLISTBUDDY_CMD" -c 'Print :CFBundleIdentifier' "$plist" 2>/dev/null)"; then
        echo "error: could not read CFBundleIdentifier from $bundle" >&2; return 1
    fi
    if [[ -z "$id" || "$id" != "$BUNDLE_ID" ]]; then
        echo "error: bundle identifier mismatch in $bundle (expected $BUNDLE_ID, got '${id:-<missing>}')" >&2; return 1
    fi
    if ! exe="$("$PLISTBUDDY_CMD" -c 'Print :CFBundleExecutable' "$plist" 2>/dev/null)"; then
        echo "error: could not read CFBundleExecutable from $bundle" >&2; return 1
    fi
    if [[ "$exe" != "$APP_NAME" ]]; then
        echo "error: CFBundleExecutable mismatch in $bundle (expected $APP_NAME, got '${exe:-<missing>}')" >&2; return 1
    fi
    if ! "$CODESIGN_CMD" --verify --deep --strict "$bundle" >/dev/null 2>&1; then
        echo "error: code signature verification failed for $bundle" >&2; return 1
    fi
    return 0
}

# Read a plist string value; return nonzero if unreadable/missing.
plist_string() {
    # $1 = key, $2 = plist path
    local val
    val="$("$PLISTBUDDY_CMD" -c "Print :$1" "$2" 2>/dev/null)" || return 1
    [[ -n "$val" ]] || return 1
    printf '%s' "$val"
}

# Validate an existing destination. Returns 0 if absent or a valid
# Unnatural bundle, nonzero (with message) otherwise. Fail closed.
validate_existing_dest() {
    local plist id
    if [[ -L "$DEST" ]]; then
        echo "error: $DEST is a symbolic link; refusing to replace it" >&2; return 1
    fi
    if [[ ! -e "$DEST" ]]; then
        return 0
    fi
    if [[ ! -d "$DEST" ]]; then
        echo "error: $DEST exists but is not a directory" >&2; return 1
    fi
    # Only Contents/ may live at the top level of a .app bundle.
    local entry base
    for entry in "$DEST"/* "$DEST"/.[!.]* "$DEST"/..?*; do
        [[ -e "$entry" || -L "$entry" ]] || continue
        base="${entry##*/}"
        if [[ "$base" != "Contents" ]]; then
            echo "error: $DEST contains unexpected entry: $base" >&2; return 1
        fi
    done
    # Reject symlinks anywhere inside the bundle. Fail closed if the
    # inspection itself fails: an empty result is not proof of no symlinks.
    local found_link
    if ! found_link="$("$FIND_CMD" "$DEST" -type l -print -quit 2>/dev/null)"; then
        echo "error: failed to inspect $DEST for symbolic links; refusing to replace it" >&2; return 1
    fi
    if [[ -n "$found_link" ]]; then
        echo "error: $DEST contains a symbolic link; refusing to replace it" >&2; return 1
    fi
    plist="$DEST/Contents/Info.plist"
    if [[ ! -f "$plist" || -L "$plist" ]]; then
        echo "error: $DEST has a missing Info.plist; refusing to replace it" >&2; return 1
    fi
    if ! "$PLUTIL_CMD" -lint "$plist" >/dev/null 2>&1; then
        echo "error: $DEST has an invalid Info.plist; refusing to replace it" >&2; return 1
    fi
    if ! id="$(plist_string CFBundleIdentifier "$plist")"; then
        echo "error: $DEST has a missing or unreadable CFBundleIdentifier; refusing to replace it" >&2; return 1
    fi
    if [[ "$id" != "$BUNDLE_ID" ]]; then
        echo "error: $DEST has bundle identifier $id, not $BUNDLE_ID; refusing to replace it" >&2; return 1
    fi
    return 0
}

# Is the exact installed executable running? Returns 0=yes, 1=no, 2=unknown.
# Identified only by exact executable path from ps output -- never by name.
installed_app_running() {
    local out line pid comm
    if ! out="$("$PS_CMD" -axo pid=,comm= 2>/dev/null)"; then
        return 2
    fi
    while IFS= read -r line; do
        # Trim leading whitespace.
        while [[ "$line" == ' '* ]]; do line="${line# }"; done
        [[ -n "$line" ]] || continue
        pid="${line%% *}"
        comm="${line#* }"
        while [[ "$comm" == ' '* ]]; do comm="${comm# }"; done
        if [[ "$comm" == "$EXPECTED_EXE" ]]; then
            return 0
        fi
    done <<EOF
$out
EOF
    return 1
}

require_not_running() {
    local rc=0
    installed_app_running || rc=$?
    if [[ "$rc" == 0 ]]; then
        echo "error: ${APP_NAME} is already running from $EXPECTED_EXE." >&2
        echo "Quit it first (e.g. from its menu bar menu), then re-run this script. No changes were made." >&2
        exit 1
    fi
    if [[ "$rc" == 2 ]]; then
        echo "error: could not determine whether ${APP_NAME} is running; aborting without changes" >&2
        exit 1
    fi
}

# --- Rollback / cleanup state -------------------------------------------
STAGE_DIR=""
BACKUP=""
STAGED=""
had_previous=0
installed_new=0
replacement_committed=0

cleanup() {
    local trap_status=$?
    # Preserve the trap's exit status.
    if [[ -n "$STAGE_DIR" && -d "$STAGE_DIR" ]]; then
        # Base the recovery decision on the actual presence of a backup,
        # not only on had_previous: an interruption between the move of
        # the previous installation into BACKUP and the had_previous=1
        # assignment must still preserve/restore the backup.
        if [[ -n "$BACKUP" && -e "$BACKUP" ]]; then
            if [[ "$replacement_committed" == 1 ]]; then
                rm -rf "$BACKUP" 2>/dev/null || true
                rm -rf "$STAGE_DIR" 2>/dev/null || true
            else
                # Replacement never committed: try to restore the backup.
                # Only delete the (uncommitted) destination if we can
                # actually restore; never delete an unrestored backup.
                if [[ -e "$DEST" || -L "$DEST" ]]; then
                    if ! rm -rf "$DEST" 2>/dev/null; then
                        echo "error: rollback incomplete: could not remove $DEST" >&2
                        echo "error: previous installation preserved at: $BACKUP" >&2
                        echo "error: staging directory preserved at: $STAGE_DIR" >&2
                        return "$trap_status"
                    fi
                fi
                if mv "$BACKUP" "$DEST" 2>/dev/null; then
                    rm -rf "$STAGE_DIR" 2>/dev/null || true
                else
                    echo "error: rollback failed; previous installation preserved at: $BACKUP" >&2
                    echo "error: staging directory preserved at: $STAGE_DIR" >&2
                    return "$trap_status"
                fi
            fi
        elif [[ "$installed_new" == 1 && "$replacement_committed" != 1 && ( -e "$DEST" || -L "$DEST" ) ]]; then
            # Fresh installation (no backup): the destination is ours and
            # the replacement never committed, so remove the invalid
            # bundle instead of leaving it behind.
            if rm -rf "$DEST" 2>/dev/null; then
                rm -rf "$STAGE_DIR" 2>/dev/null || true
            else
                echo "error: rollback incomplete: could not remove uncommitted $DEST" >&2
                echo "error: staging directory preserved at: $STAGE_DIR" >&2
            fi
        else
            rm -rf "$STAGE_DIR" 2>/dev/null || true
        fi
    fi
    return "$trap_status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# --- Preflight: no mutation of the installation before these pass --------
if ! validate_existing_dest; then
    exit 1
fi
require_not_running

# --- Build and verify ----------------------------------------------------
echo "Building ${APP_NAME}..."
if ! "$BUILD_CMD"; then
    echo "error: build failed" >&2; exit 1
fi
if ! verify_bundle "$BUILT"; then
    echo "error: build verification failed" >&2; exit 1
fi
echo "Build verified."

mkdir -p "$HOME/Applications" || fail "could not create $HOME/Applications"
STAGE_DIR="$(mktemp -d "$HOME/Applications/.${APP_NAME}-staging.XXXXXX")" \
    || fail "could not create staging directory"
BACKUP="$STAGE_DIR/previous.app"
STAGED="$STAGE_DIR/${APP_NAME}.app"

if ! cp -R "$BUILT" "$STAGED"; then
    echo "error: staging copy failed" >&2; exit 1
fi
if ! verify_bundle "$STAGED"; then
    echo "error: staged bundle verification failed" >&2; exit 1
fi

# Re-check just before swapping (app may have started during the build).
require_not_running
if ! validate_existing_dest; then
    exit 1
fi

# --- Swap, keeping the previous installation as a backup -----------------
if [[ -d "$DEST" ]]; then
    had_previous=1
    if ! mv "$DEST" "$BACKUP"; then
        echo "error: could not move existing installation aside" >&2; exit 1
    fi
fi

if ! mv "$STAGED" "$DEST"; then
    echo "error: replacement failed; restoring previous installation" >&2
    exit 1
fi

installed_new=1
if ! verify_bundle "$DEST"; then
    echo "error: installed bundle verification failed; restoring previous installation" >&2
    exit 1
fi

# Launch only after verification; do not drop the backup until launch
# succeeds. If launch fails, the EXIT trap restores the backup.
if ! "$OPEN_CMD" "$DEST"; then
    echo "error: launch request failed; restoring previous installation" >&2
    exit 1
fi

replacement_committed=1
if [[ "$had_previous" == 1 ]]; then
    if ! rm -rf "$BACKUP" 2>/dev/null; then
        # Verified and launched, but backup could not be removed: keep it
        # (harmless) rather than risk deleting it. Report it.
        echo "warning: previous installation backup retained at: $BACKUP" >&2
        # Mark committed so trap cleans stage only if backup already gone;
        # if still present the trap's committed path retries removal.
    fi
fi
echo "Installed $DEST"
