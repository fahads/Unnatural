#!/usr/bin/env bash
# Isolated regression tests for install.sh / uninstall.sh.
# Everything lives under a temporary directory INSIDE this repository
# (removed on exit). Real HOME, real app, login items and preferences
# are never touched. All external tools are mocked via env overrides.
set -u
# No `set -e`: tests assert exit codes explicitly.

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_ROOT="$(mktemp -d "$REPO_ROOT/.test-tmp.XXXXXX")" || { echo "error: could not create temporary test directory" >&2; exit 1; }
# Validate the test root before registering cleanup or creating fixtures:
# it must be nonempty, an existing directory, and inside this repository.
if [[ -z "$TEST_ROOT" || ! -d "$TEST_ROOT" ]]; then
    echo "error: invalid temporary test directory: '${TEST_ROOT:-<empty>}'" >&2; exit 1
fi
case "$TEST_ROOT" in
    "$REPO_ROOT"/.test-tmp.*) ;;
    *) echo "error: temporary test directory is outside the repository: $TEST_ROOT" >&2; exit 1 ;;
esac
# Restore permissions that some tests deliberately revoke, then clean up.
# Cleanup only ever removes the validated .test-tmp.* directory above.
cleanup_tests() {
    case "$TEST_ROOT" in
        "$REPO_ROOT"/.test-tmp.*) ;;
        *) echo "error: refusing to clean up unexpected directory: $TEST_ROOT" >&2; return ;;
    esac
    chmod -R u+rwx "$TEST_ROOT" 2>/dev/null || true
    if [[ "${KEEP_TESTS:-0}" == 1 ]]; then echo "TEST_ROOT preserved: $TEST_ROOT"; else rm -rf "$TEST_ROOT"; fi
}
trap cleanup_tests EXIT

PASS=0; FAIL=0
pass() { PASS=$((PASS+1)); echo "PASS: $1"; }
fail() { FAIL=$((FAIL+1)); echo "FAIL: $1${2:+ -- $2}"; }
assert_rc() { # desc expected actual
    if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1" "expected rc $2, got $3"; fi
}
assert_contains() { # desc haystack needle
    case "$2" in *"$3"*) pass "$1" ;; *) fail "$1" "missing: $3" ;; esac
}
assert_file() { [[ -f "$2" ]] && pass "$1" || fail "$1" "missing file: $2"; }
assert_absent() { [[ ! -e "$2" && ! -L "$2" ]] && pass "$1" || fail "$1" "should be absent: $2"; }

# ---- mocks ---------------------------------------------------------------
BIN="$TEST_ROOT/bin"; mkdir -p "$BIN"
cat > "$BIN/plistbuddy" <<'MOCK'
#!/usr/bin/env bash
# Usage: plistbuddy -c 'Print :KEY' FILE
key=""; file=""
while [[ $# -gt 0 ]]; do case "$1" in -c) key="$2"; shift 2;; *) file="$1"; shift;; esac; done
[[ -f "$file" ]] || exit 1
name="${key#Print :}"
awk -v k="$name" '
  { idx=index($0, "<key>"k"</key>"); if (idx) { rest=substr($0, idx+length(k)+11); s=index(rest, "<string>"); e=index(rest, "</string>"); if (s && e>s) {print substr(rest, s+8, e-s-8); exit} exit 1 } }' "$file"
MOCK
cat > "$BIN/plutil" <<'MOCK'
#!/usr/bin/env bash
# plutil -lint FILE : succeed only for plausible plist XML.
file="${@: -1}"
[[ -f "$file" ]] || exit 1
grep -q '<plist' "$file" && grep -q '</plist>' "$file"
MOCK
cat > "$BIN/codesign" <<'MOCK'
#!/usr/bin/env bash
# MOCK_CODESIGN_FAIL=1: always fail. MOCK_CODESIGN_FAIL_DEST=1: fail only
# for bundles under an Applications dir. MOCK_CODESIGN_LOCK=1: when failing
# for a destination, make MOCK_LOCK_DIR read-only (simulates rollback failure).
bundle="${@: -1}"
fail=0
[[ "${MOCK_CODESIGN_FAIL:-0}" == 1 ]] && fail=1
if [[ "${MOCK_CODESIGN_FAIL_DEST:-0}" == 1 && -n "${MOCK_DEST:-}" && "$bundle" == "$MOCK_DEST" ]]; then fail=1; fi
if [[ "$fail" == 1 && "${MOCK_CODESIGN_LOCK:-0}" == 1 && -n "${MOCK_LOCK_DIR:-}" ]]; then
    chmod 555 "$MOCK_LOCK_DIR" 2>/dev/null || true
fi
[[ "$fail" == 0 ]]
MOCK
cat > "$BIN/open" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${MOCK_OPEN_LOG:-/dev/null}"
exit "${MOCK_OPEN_EXIT:-0}"
MOCK
cat > "$BIN/ps" <<'MOCK'
#!/usr/bin/env bash
if [[ -n "${MOCK_PS_OUTPUT:-}" && -f "$MOCK_PS_OUTPUT" ]]; then cat "$MOCK_PS_OUTPUT"; fi
exit 0
MOCK
cat > "$BIN/build" <<'MOCK'
#!/usr/bin/env bash
printf 'build\n' >> "${MOCK_BUILD_LOG:-/dev/null}"
[[ "${MOCK_BUILD_FAIL:-0}" == 1 ]] && exit 1
mkdir -p build
rm -rf "build/Unnatural.app"
cp -R "$MOCK_FIXTURE_APP" "build/Unnatural.app"
MOCK
cat > "$BIN/find" <<'MOCK'
#!/usr/bin/env bash
if [[ "${MOCK_FIND_FAIL:-0}" == 1 ]]; then echo "find: simulated inspection failure" >&2; exit 1; fi
exec /usr/bin/find "$@"
MOCK
cat > "$BIN/mv" <<'MOCK'
#!/usr/bin/env bash
# Pass through to the real mv. When MOCK_MV_KILL_AFTER_BACKUP=1 and this
# move relocates an .app into previous.app (the installer's backup move),
# deliver SIGTERM to the installer (the parent process) immediately
# afterwards, before it can run its next statement.
src="${1:-}"; dst="${2:-}"
/bin/mv "$@" || exit $?
if [[ "${MOCK_MV_KILL_AFTER_BACKUP:-0}" == 1 && "$src" == *.app && "$dst" == */previous.app ]]; then
    kill -TERM "$PPID" 2>/dev/null || true
fi
MOCK
chmod +x "$BIN"/*

# ---- fixtures --------------------------------------------------------------
make_bundle() {
    # $1=dir $2=id (empty=omit) $3=exe(1/0) $4=icon(1/0) $5=valid_plist(1/0) $6=marker(0/1) $7=exe_name
    local dir="$1" id="$2" has_exe="$3" has_icon="$4" valid="$5" marker="${6:-0}" exe_name="${7:-Unnatural}"
    mkdir -p "$dir/Contents/MacOS" "$dir/Contents/Resources"
    if [[ "$has_exe" == 1 ]]; then printf 'binary %s\n' "$marker" > "$dir/Contents/MacOS/$exe_name"; chmod +x "$dir/Contents/MacOS/$exe_name"; fi
    if [[ "$has_icon" == 1 ]]; then printf 'icon\n' > "$dir/Contents/Resources/Unnatural.icns"; fi
    if [[ "$valid" == 0 ]]; then printf 'not a plist\n' > "$dir/Contents/Info.plist"; return; fi
    {
        echo '<?xml version="1.0" encoding="UTF-8"?>'
        echo '<plist version="1.0"><dict>'
        echo "    <key>CFBundleExecutable</key><string>$exe_name</string>"
        if [[ -n "$id" ]]; then echo "    <key>CFBundleIdentifier</key><string>$id</string>"; fi
        echo '    <key>CFBundleName</key><string>Unnatural</string>'
        echo '</dict></plist>'
    } > "$dir/Contents/Info.plist"
    if [[ "$marker" == 1 ]]; then printf 'previous\n' > "$dir/Contents/Resources/marker-previous"; fi
}

setup_case() {
    # $1=name  -> sets CASE, HOME_DIR, SANDBOX, DEST, FIXTURE
    CASE="$TEST_ROOT/$1"; HOME_DIR="$CASE/home"; SANDBOX="$CASE/repo"
    mkdir -p "$HOME_DIR/Applications" "$SANDBOX"
    cp "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" "$SANDBOX/"
    chmod +x "$SANDBOX"/*.sh
    DEST="$HOME_DIR/Applications/Unnatural.app"
    FIXTURE="$CASE/fixture.app"
    export HOME="$HOME_DIR"
    export UNNATURAL_BUILD_COMMAND="$BIN/build" UNNATURAL_OPEN_COMMAND="$BIN/open" \
           UNNATURAL_PS_COMMAND="$BIN/ps" UNNATURAL_PLUTIL="$BIN/plutil" \
           UNNATURAL_PLISTBUDDY="$BIN/plistbuddy" UNNATURAL_CODESIGN="$BIN/codesign" \
           UNNATURAL_FIND="$BIN/find"
    export MOCK_OPEN_LOG="$CASE/open.log" MOCK_BUILD_LOG="$CASE/build.log"
    export MOCK_FIXTURE_APP="$FIXTURE" MOCK_PS_OUTPUT="$CASE/ps.txt" MOCK_DEST="$DEST"
    unset MOCK_CODESIGN_FAIL MOCK_CODESIGN_FAIL_DEST MOCK_CODESIGN_LOCK MOCK_LOCK_DIR MOCK_BUILD_FAIL MOCK_OPEN_EXIT MOCK_FIND_FAIL MOCK_MV_KILL_AFTER_BACKUP
    export PATH="$BIN:$PATH"
    : > "$MOCK_OPEN_LOG"; : > "$MOCK_BUILD_LOG"; : > "$MOCK_PS_OUTPUT"
}
run_install() { (cd "$SANDBOX" && ./install.sh >"$CASE/out.txt" 2>"$CASE/err.txt"); echo $?; }
run_uninstall() { (cd "$SANDBOX" && ./uninstall.sh "$@" >"$CASE/out.txt" 2>"$CASE/err.txt"); echo $?; }

# 1 Fresh installation
setup_case case1; make_bundle "$FIXTURE" io.github.fahads.Unnatural 1 1 1 0
rc=$(run_install); assert_rc "1 fresh install rc" 0 "$rc"
assert_file "1 fresh install installed" "$DEST/Contents/MacOS/Unnatural"
assert_contains "1 fresh install launched" "$(cat "$MOCK_OPEN_LOG")" "$DEST"

# 2 Successful upgrade
setup_case case2; make_bundle "$DEST" io.github.fahads.Unnatural 1 1 1 1
make_bundle "$FIXTURE" io.github.fahads.Unnatural 1 1 1 0
rc=$(run_install); assert_rc "2 upgrade rc" 0 "$rc"
assert_file "2 upgrade replaced" "$DEST/Contents/MacOS/Unnatural"
[[ ! -f "$DEST/Contents/Resources/marker-previous" ]] && pass "2 upgrade removed previous" || fail "2 upgrade removed previous"

# 3 Failed replacement, successful rollback (codesign fails only at DEST)
setup_case case3; make_bundle "$DEST" io.github.fahads.Unnatural 1 1 1 1
make_bundle "$FIXTURE" io.github.fahads.Unnatural 1 1 1 0
export MOCK_CODESIGN_FAIL_DEST=1
rc=$(run_install); assert_rc "3 failed replacement rc nonzero" 1 "$rc"
assert_file "3 rollback restored previous" "$DEST/Contents/Resources/marker-previous"
assert_contains "3 rollback message" "$(cat "$CASE/err.txt")" "restoring previous"

# 4 Failed rollback preserves backup (DEST verify fails and Applications locked)
setup_case case4; make_bundle "$DEST" io.github.fahads.Unnatural 1 1 1 1
make_bundle "$FIXTURE" io.github.fahads.Unnatural 1 1 1 0
export MOCK_CODESIGN_FAIL_DEST=1 MOCK_CODESIGN_LOCK=1 MOCK_LOCK_DIR="$HOME_DIR/Applications"
rc=$(run_install); assert_rc "4 failed rollback rc nonzero" 1 "$rc"
chmod 755 "$HOME_DIR/Applications" 2>/dev/null || true
backup_path="$(grep -o "$HOME_DIR/Applications/[^ ]*previous\.app" "$CASE/err.txt" | head -1)"
assert_contains "4 backup path printed" "$(cat "$CASE/err.txt")" "previous installation preserved at:"
if [[ -n "$backup_path" && -f "$backup_path/Contents/Resources/marker-previous" ]]; then pass "4 backup preserved"; else fail "4 backup preserved" "backup_path=$backup_path"; fi

# 5 Incorrect bundle identifier (built bundle)
setup_case case5; make_bundle "$FIXTURE" com.example.Other 1 1 1 0
rc=$(run_install); [[ "$rc" != 0 ]] && pass "5 wrong id rejected" || fail "5 wrong id rejected" "rc=$rc"
assert_absent "5 wrong id not installed" "$DEST"

# 6 Missing bundle identifier
setup_case case6; make_bundle "$FIXTURE" "" 1 1 1 0
rc=$(run_install); [[ "$rc" != 0 ]] && pass "6 missing id rejected" || fail "6 missing id rejected" "rc=$rc"
assert_absent "6 missing id not installed" "$DEST"

# 7 Missing executable
setup_case case7; make_bundle "$FIXTURE" io.github.fahads.Unnatural 0 1 1 0
rc=$(run_install); [[ "$rc" != 0 ]] && pass "7 missing exe rejected" || fail "7 missing exe rejected" "rc=$rc"

# 8 Invalid code signature
setup_case case8; make_bundle "$FIXTURE" io.github.fahads.Unnatural 1 1 1 0
export MOCK_CODESIGN_FAIL=1
rc=$(run_install); [[ "$rc" != 0 ]] && pass "8 bad signature rejected" || fail "8 bad signature rejected" "rc=$rc"
assert_absent "8 bad signature not installed" "$DEST"

# 9 Symbolic-link destination
setup_case case9; make_bundle "$FIXTURE" io.github.fahads.Unnatural 1 1 1 0
ln -s /nonexistent-target "$DEST"
rc=$(run_install); [[ "$rc" != 0 ]] && pass "9 install symlink rejected" || fail "9 install symlink rejected" "rc=$rc"
[[ -L "$DEST" ]] && pass "9 symlink untouched" || fail "9 symlink untouched"
rc=$(run_uninstall --yes); [[ "$rc" != 0 ]] && pass "9 uninstall symlink rejected" || fail "9 uninstall symlink rejected" "rc=$rc"

# 10 Safe uninstallation (prompt and --yes)
setup_case case10; make_bundle "$DEST" io.github.fahads.Unnatural 1 1 1 1
printf 'y\n' | (cd "$SANDBOX" && ./uninstall.sh >"$CASE/out.txt" 2>"$CASE/err.txt"); rc=$?
assert_rc "10 uninstall prompt rc" 0 "$rc"; assert_absent "10 uninstall removed" "$DEST"
make_bundle "$DEST" io.github.fahads.Unnatural 1 1 1 1
rc=$(run_uninstall --yes); assert_rc "10 uninstall --yes rc" 0 "$rc"; assert_absent "10 uninstall --yes removed" "$DEST"
rc=$(run_uninstall --yes); assert_rc "10 uninstall absent graceful" 0 "$rc"

# 11 Unrelated app refused (both scripts)
setup_case case11; make_bundle "$DEST" com.example.Other 1 1 1 0
make_bundle "$FIXTURE" io.github.fahads.Unnatural 1 1 1 0
rc=$(run_install); [[ "$rc" != 0 ]] && pass "11 install refuses unrelated" || fail "11 install refuses unrelated"
rc=$(run_uninstall --yes); [[ "$rc" != 0 ]] && pass "11 uninstall refuses unrelated" || fail "11 uninstall refuses unrelated"
assert_file "11 unrelated preserved" "$DEST/Contents/MacOS/Unnatural"

# 12 Paths containing spaces
CASE="$TEST_ROOT/case 12 with spaces"; HOME_DIR="$CASE/home with spaces"; SANDBOX="$CASE/repo with spaces"
mkdir -p "$HOME_DIR/Applications" "$SANDBOX"
cp "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" "$SANDBOX/"; chmod +x "$SANDBOX"/*.sh
DEST="$HOME_DIR/Applications/Unnatural.app"; FIXTURE="$CASE/fixture.app"
export HOME="$HOME_DIR" MOCK_OPEN_LOG="$CASE/open.log" MOCK_BUILD_LOG="$CASE/build.log" MOCK_FIXTURE_APP="$FIXTURE" MOCK_PS_OUTPUT="$CASE/ps.txt" MOCK_DEST="$DEST" UNNATURAL_FIND="$BIN/find"
export PATH="$BIN:$PATH"
: > "$MOCK_OPEN_LOG"; : > "$MOCK_BUILD_LOG"; : > "$MOCK_PS_OUTPUT"
make_bundle "$FIXTURE" io.github.fahads.Unnatural 1 1 1 0
rc=$(run_install); assert_rc "12 spaces install rc" 0 "$rc"
assert_file "12 spaces installed" "$DEST/Contents/MacOS/Unnatural"
rc=$(run_uninstall --yes); assert_rc "12 spaces uninstall rc" 0 "$rc"

# 13 Running installed app handled safely; unrelated same-named process ignored
setup_case case13; make_bundle "$DEST" io.github.fahads.Unnatural 1 1 1 1
make_bundle "$FIXTURE" io.github.fahads.Unnatural 1 1 1 0
printf '123 %s\n124 /Applications/SomeGame.app/Contents/MacOS/Unnatural\n' "$DEST/Contents/MacOS/Unnatural" > "$MOCK_PS_OUTPUT"
rc=$(run_install); [[ "$rc" != 0 ]] && pass "13 running installed refused" || fail "13 running installed refused"
assert_file "13 installed untouched" "$DEST/Contents/Resources/marker-previous"
[[ ! -s "$MOCK_BUILD_LOG" ]] && pass "13 no build while running" || fail "13 no build while running"
printf '124 /Applications/SomeGame.app/Contents/MacOS/Unnatural\n125 /usr/bin/Unnatural\n' > "$MOCK_PS_OUTPUT"
rc=$(run_install); assert_rc "13 unrelated same-name ignored" 0 "$rc"
# Uninstall also refuses while exact app runs
printf '123 %s\n' "$DEST/Contents/MacOS/Unnatural" > "$MOCK_PS_OUTPUT"
rc=$(run_uninstall --yes); [[ "$rc" != 0 ]] && pass "13 uninstall refuses while running" || fail "13 uninstall refuses while running"

# 14 SIGTERM immediately after previous app is moved into backup (mv mock kills parent)
setup_case case14; make_bundle "$DEST" io.github.fahads.Unnatural 1 1 1 1
make_bundle "$FIXTURE" io.github.fahads.Unnatural 1 1 1 0
export MOCK_MV_KILL_AFTER_BACKUP=1
rc=$(run_install); unset MOCK_MV_KILL_AFTER_BACKUP
[[ "$rc" != 0 ]] && pass "14 interrupted upgrade exits nonzero" || fail "14 interrupted upgrade exits nonzero" "rc=$rc"
if [[ -f "$DEST/Contents/Resources/marker-previous" ]]; then
    pass "14 previous installation restored after SIGTERM"
elif [[ -f "$HOME_DIR"/Applications/.Unnatural-staging.*/previous.app/Contents/Resources/marker-previous ]]; then
    pass "14 backup preserved at staging path after SIGTERM"
else
    fail "14 previous installation restored/preserved after SIGTERM"
fi

# 15 Failed fresh installation (DEST signature verification) leaves no invalid app
setup_case case15; make_bundle "$FIXTURE" io.github.fahads.Unnatural 1 1 1 0
export MOCK_CODESIGN_FAIL_DEST=1
rc=$(run_install); [[ "$rc" != 0 ]] && pass "15 failed fresh install rc nonzero" || fail "15 failed fresh install rc nonzero" "rc=$rc"
assert_absent "15 no invalid app left at destination" "$DEST"

# 16 Launch request failure: fresh install leaves nothing; upgrade restores previous
setup_case case16; make_bundle "$FIXTURE" io.github.fahads.Unnatural 1 1 1 0
export MOCK_OPEN_EXIT=1
rc=$(run_install); [[ "$rc" != 0 ]] && pass "16 fresh launch failure rc nonzero" || fail "16 fresh launch failure rc nonzero" "rc=$rc"
assert_absent "16 fresh launch failure leaves nothing" "$DEST"
setup_case case16b; make_bundle "$DEST" io.github.fahads.Unnatural 1 1 1 1
make_bundle "$FIXTURE" io.github.fahads.Unnatural 1 1 1 0
export MOCK_OPEN_EXIT=1
rc=$(run_install); [[ "$rc" != 0 ]] && pass "16 upgrade launch failure rc nonzero" || fail "16 upgrade launch failure rc nonzero" "rc=$rc"
assert_file "16 upgrade launch failure restored previous" "$DEST/Contents/Resources/marker-previous"

# 17 find inspection failure fails closed (install and uninstall)
setup_case case17; make_bundle "$DEST" io.github.fahads.Unnatural 1 1 1 1
make_bundle "$FIXTURE" io.github.fahads.Unnatural 1 1 1 0
export MOCK_FIND_FAIL=1
rc=$(run_install); [[ "$rc" != 0 ]] && pass "17 install refuses on find failure" || fail "17 install refuses on find failure" "rc=$rc"
assert_file "17 install find failure leaves previous unchanged" "$DEST/Contents/Resources/marker-previous"
rc=$(run_uninstall --yes); [[ "$rc" != 0 ]] && pass "17 uninstall refuses on find failure" || fail "17 uninstall refuses on find failure" "rc=$rc"
assert_file "17 uninstall find failure leaves app unchanged" "$DEST/Contents/Resources/marker-previous"
assert_contains "17 find failure reported" "$(cat "$CASE/err.txt")" "failed to inspect"

echo "----"
echo "Passed: $PASS  Failed: $FAIL"
[[ "$FAIL" == 0 ]]
