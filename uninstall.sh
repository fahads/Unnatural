#!/usr/bin/env bash
# Remove Unnatural from ~/Applications. No sudo required.
# Removes only a verified Unnatural bundle. Does not change the user's
# natural-scrolling preference and never terminates any process.
set -euo pipefail

APP_NAME="Unnatural"
BUNDLE_ID="io.github.fahads.Unnatural"
DEST="$HOME/Applications/${APP_NAME}.app"
EXPECTED_EXE="$DEST/Contents/MacOS/${APP_NAME}"

PS_CMD="${UNNATURAL_PS_COMMAND:-ps}"
PLUTIL_CMD="${UNNATURAL_PLUTIL:-plutil}"
PLISTBUDDY_CMD="${UNNATURAL_PLISTBUDDY:-/usr/libexec/PlistBuddy}"
FIND_CMD="${UNNATURAL_FIND:-find}"

fail() { echo "error: $*" >&2; exit "${2:-1}"; }

assume_yes=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            echo "Usage: ./uninstall.sh [--yes]"
            echo "Removes $DEST after verifying its bundle identifier is $BUNDLE_ID."
            echo "Quit Unnatural and disable Launch at Login first if enabled."
            exit 0 ;;
        --yes|-y) assume_yes=1 ;;
        *) fail "unknown argument: $1 (see --help)" 2 ;;
    esac
    shift
done

plist_string() {
    local val
    val="$("$PLISTBUDDY_CMD" -c "Print :$1" "$2" 2>/dev/null)" || return 1
    [[ -n "$val" ]] || return 1
    printf '%s' "$val"
}

# Is the exact installed executable running? 0=yes, 1=no, 2=unknown.
# Identified only by exact executable path -- never by name.
installed_app_running() {
    local out line comm
    if ! out="$("$PS_CMD" -axo pid=,comm= 2>/dev/null)"; then
        return 2
    fi
    while IFS= read -r line; do
        while [[ "$line" == ' '* ]]; do line="${line# }"; done
        [[ -n "$line" ]] || continue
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

# Absent installation is graceful -- but a dangling symlink is not absence.
if [[ -L "$DEST" ]]; then
    fail "$DEST is a symbolic link; refusing to remove it" 2
fi
if [[ ! -e "$DEST" ]]; then
    echo "${APP_NAME} is not installed at $DEST; nothing to remove."
    exit 0
fi
if [[ ! -d "$DEST" ]]; then
    fail "$DEST exists but is not a directory; refusing to remove it" 2
fi

# Validate bundle identity before any removal (fail closed).
local_entry=""
for local_entry in "$DEST"/* "$DEST"/.[!.]* "$DEST"/..?*; do
    [[ -e "$local_entry" || -L "$local_entry" ]] || continue
    if [[ "${local_entry##*/}" != "Contents" ]]; then
        fail "$DEST contains unexpected entry: ${local_entry##*/}; refusing to remove it" 2
    fi
done
if ! found_link="$("$FIND_CMD" "$DEST" -type l -print -quit 2>/dev/null)"; then
    fail "failed to inspect $DEST for symbolic links; refusing to remove it" 2
fi
if [[ -n "$found_link" ]]; then
    fail "$DEST contains a symbolic link; refusing to remove it" 2
fi
plist="$DEST/Contents/Info.plist"
if [[ ! -f "$plist" || -L "$plist" ]]; then
    fail "$DEST has a missing Info.plist; refusing to remove it" 2
fi
if ! "$PLUTIL_CMD" -lint "$plist" >/dev/null 2>&1; then
    fail "$DEST has an invalid Info.plist; refusing to remove it" 2
fi
if ! actual_id="$(plist_string CFBundleIdentifier "$plist")"; then
    fail "$DEST has a missing or unreadable CFBundleIdentifier; refusing to remove it" 2
fi
if [[ "$actual_id" != "$BUNDLE_ID" ]]; then
    fail "$DEST has bundle identifier $actual_id, not $BUNDLE_ID; refusing to remove it" 2
fi

rc=0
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

echo "Before removing ${APP_NAME}:"
echo "  1. If Launch at Login is enabled, disable it in Unnatural's menu"
echo "     (right-click the menu bar icon). After removal, also check"
echo "     System Settings > General > Login Items for any leftover entry."
echo "  2. Quit Unnatural if it is running."
echo "Uninstalling does not change your natural-scrolling preference."
echo "This will remove: $DEST"

if [[ "$assume_yes" != 1 ]]; then
    printf 'Remove %s? [y/N] ' "$DEST"
    if ! IFS= read -r reply; then
        echo "Aborted." >&2; exit 1
    fi
    case "$reply" in
        y|Y|yes|YES) ;;
        *) echo "Aborted." >&2; exit 1 ;;
    esac
fi

if ! rm -rf "$DEST"; then
    fail "failed to remove $DEST"
fi
if [[ -e "$DEST" || -L "$DEST" ]]; then
    fail "failed to remove $DEST"
fi
echo "Removed $DEST."
