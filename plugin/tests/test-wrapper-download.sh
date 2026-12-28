#!/bin/bash
# Tests for bin/che-apple-mail-mcp-wrapper.sh download-chain integrity (#392, #393).
# Round-2 suite (#398 verify round 1): HTTP-code-aware mock, definitive-404-only
# marker with TTL, transient-keeps-installed, degraded_pin runtime field + hook
# suppression, sidecar-absent honesty, legacy no-binary_version semantics.
#
# Mock strategy:
# - PATH-shim `curl` routes by URL against per-case scenario files:
#     $SCEN/<ep>.body  — response body (ep: api_pinned / api_latest / sha / binary)
#     $SCEN/<ep>.code  — HTTP status (default: 200 if body exists, else 404;
#                        "000" simulates a transport failure: prints 000, exit 6)
#   The wrapper reads status via `-w '%{http_code}'`, exactly like real curl.
# - HOME override puts INSTALL_DIR / sidecar / runtime / marker under $TEST_DIR.
# - The installed "binary" is a tiny sh script printing a token, so
#   `exec "$BINARY"` terminates the subshell run cleanly.

set -u

TEST_DIR=$(mktemp -d -t test-wrapper-download.XXXXXX) && [ -n "$TEST_DIR" ] && [ -d "$TEST_DIR" ] \
    || { echo "ERROR: mktemp -d failed" >&2; exit 2; }
PASS=0
FAIL=0
FAIL_DETAIL=""

cleanup() {
    for pid in $(cat "$TEST_DIR/mock_pids" 2>/dev/null); do
        kill -KILL "$pid" 2>/dev/null || true
    done
    rm -rf "$TEST_DIR"
}
trap cleanup EXIT

BIN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../bin" && pwd)"
REAL_WRAPPER="$BIN_DIR/che-apple-mail-mcp-wrapper.sh"
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../hooks" && pwd)"
REAL_HOOK="$HOOK_DIR/session-start.sh"
[ -f "$REAL_WRAPPER" ] || { echo "ERROR: wrapper not found" >&2; exit 2; }
[ -f "$REAL_HOOK" ] || { echo "ERROR: hook not found" >&2; exit 2; }

FAKE_PLUGIN="$TEST_DIR/fake-plugin"
mkdir -p "$FAKE_PLUGIN/bin" "$FAKE_PLUGIN/hooks" "$FAKE_PLUGIN/.claude-plugin"
cp "$REAL_WRAPPER" "$FAKE_PLUGIN/bin/che-apple-mail-mcp-wrapper.sh"
cp "$REAL_HOOK" "$FAKE_PLUGIN/hooks/session-start.sh"
chmod +x "$FAKE_PLUGIN/bin/che-apple-mail-mcp-wrapper.sh" "$FAKE_PLUGIN/hooks/session-start.sh"

SCEN="$TEST_DIR/scenario"
SHIM="$TEST_DIR/shim"
mkdir -p "$SCEN" "$SHIM"

cat > "$SHIM/curl" <<'SHIMEOF'
#!/bin/bash
SCEN="${WRAPPER_TEST_SCEN:?}"
url=""; out=""; want_code=""; prev=""
for a in "$@"; do
    [ "$prev" = "-o" ] && out="$a"
    [ "$prev" = "-w" ] && want_code="yes"
    case "$a" in https://*) url="$a" ;; esac
    prev="$a"
done
ep="binary"
case "$url" in
    *"/releases/tags/"*)  ep="api_pinned" ;;
    *"/releases/latest"*) ep="api_latest" ;;
    *.sha256)             ep="sha" ;;
esac
# Record the timeout the wrapper asked for. Without this the mock silently
# accepts any --max-time, and #398 R2's verified regression (the 18 MB binary
# download collapsed onto the metadata call's 30s budget, so a slow link could
# never finish a fresh install) is invisible to the entire suite.
mt=""; prev2=""
for a in "$@"; do [ "$prev2" = "--max-time" ] && mt="$a"; prev2="$a"; done
[ -n "${WRAPPER_TEST_TIMEOUT_LOG:-}" ] && printf '%s %s\n' "$ep" "$mt" >> "$WRAPPER_TEST_TIMEOUT_LOG"
# Record each call's URL ("(no url)" when it has none), so a case can check
# which release the wrapper asked for, or that it asked for none (#818). A call
# that cannot be recorded stops the whole suite: an unrecorded call must never
# read as "no call".
if [ -n "${WRAPPER_TEST_URL_LOG:-}" ]; then
    if ! printf '%s\n' "${url:-(no url)}" >> "$WRAPPER_TEST_URL_LOG"; then
        echo "curl shim: cannot record a call in $WRAPPER_TEST_URL_LOG; stopping the suite" >&2
        case "${WRAPPER_TEST_SUITE_PID:-}" in
            ''|*[!0-9]*) ;;
            *) kill -TERM "$WRAPPER_TEST_SUITE_PID" 2>/dev/null ;;
        esac
        exit 98
    fi
fi
if [ "$ep" = binary ] && [ -f "$SCEN/pause-download" ]; then
    touch "$SCEN/download-ready"
    while [ ! -f "$SCEN/release-download" ]; do [ -d "$SCEN" ] || exit 99; sleep 0.02; done
fi
body="$SCEN/$ep.body"
codef="$SCEN/$ep.code"
if [ -f "$codef" ]; then code=$(cat "$codef"); elif [ -f "$body" ]; then code=200; else code=404; fi
if [ "$code" = "000" ]; then
    [ -n "$want_code" ] && printf '000'
    exit 6
fi
if [ -f "$body" ]; then
    if [ -n "$out" ]; then cp "$body" "$out"; else cat "$body"; fi
fi
[ -n "$want_code" ] && printf '%s' "$code"
exit 0
SHIMEOF
chmod +x "$SHIM/curl"

RUN_PATH="$SHIM:/usr/bin:/bin"
TEST_HOME="$TEST_DIR/home"

RUNTIME="$TEST_HOME/bin/.CheAppleMailMCP.runtime.json"
SIDECAR="$TEST_HOME/bin/.CheAppleMailMCP.version"
MARKER="$TEST_HOME/bin/.CheAppleMailMCP.fallback-tried"

write_plugin_json() {
    printf '{"name":"test","version":"9.9.9","binary_version":"%s"}\n' "$1" \
        > "$FAKE_PLUGIN/.claude-plugin/plugin.json"
}
write_plugin_json_legacy() {
    printf '{"name":"test","version":"%s"}\n' "$1" \
        > "$FAKE_PLUGIN/.claude-plugin/plugin.json"
}
DL_PREFIX="https://github.com/PsychQuant/che-apple-mail-mcp/releases/download"

write_api() {
    # $1 endpoint (api_pinned/api_latest), $2 version tag, $3 with_sha (yes/no)
    # $4 (optional) "compact" — emit MINIFIED JSON, one line, no whitespace.
    #
    # Round 1's mock was reshaped to one-asset-per-line to accommodate a
    # line-based parser; #398 round 2 hardened the parser instead, so the
    # fixture is free to look like the real thing. URLs carry the real
    # release-download prefix because the wrapper now pins host+path — a
    # fixture on a made-up host would test a code path users never hit.
    if [ "${4:-}" = "compact" ]; then
        {
            printf '{"tag_name":"v%s","assets":[' "$2"
            printf '{"name":"CheAppleMailMCP","browser_download_url":"%s/v%s/CheAppleMailMCP"}' "$DL_PREFIX" "$2"
            if [ "$3" = "yes" ]; then
                printf ',{"name":"CheAppleMailMCP.sha256","browser_download_url":"%s/v%s/CheAppleMailMCP.sha256"}' "$DL_PREFIX" "$2"
            fi
            printf '],"tarball_url":"https://api.github.com/repos/PsychQuant/che-apple-mail-mcp/tarball/v%s","zipball_url":"https://api.github.com/repos/PsychQuant/che-apple-mail-mcp/zipball/v%s"}\n' "$2" "$2"
        } > "$SCEN/$1.body"
        return
    fi
    {
        printf '{"assets": [\n'
        printf '  {"name": "CheAppleMailMCP", "browser_download_url": "%s/v%s/CheAppleMailMCP"}' "$DL_PREFIX" "$2"
        if [ "$3" = "yes" ]; then
            printf ',\n  {"name": "CheAppleMailMCP.sha256", "browser_download_url": "%s/v%s/CheAppleMailMCP.sha256"}' "$DL_PREFIX" "$2"
        fi
        printf '\n]}\n'
    } > "$SCEN/$1.body"
}
write_mock_binary_content() {
    printf '#!/bin/sh\necho %s\nexit 0\n' "$1" > "$SCEN/binary.body"
}
write_matching_sha() {
    shasum -a 256 "$SCEN/binary.body" | awk '{print $1}' > "$SCEN/sha.body"
}
seed_installed() {
    mkdir -p "$TEST_HOME/bin"
    printf '#!/bin/sh\necho %s\nexit 0\n' "$1" > "$TEST_HOME/bin/CheAppleMailMCP"
    chmod +x "$TEST_HOME/bin/CheAppleMailMCP"
    if [ "$2" != "NONE" ]; then printf '%s\n' "$2" > "$SIDECAR"; fi
}
run_wrapper() {
    HOME="$TEST_HOME" PATH="$RUN_PATH" WRAPPER_TEST_SCEN="$SCEN" \
        WRAPPER_TEST_TIMEOUT_LOG="$TEST_DIR/curl-timeouts.log" \
        WRAPPER_TEST_URL_LOG="$TEST_DIR/curl-urls.log" WRAPPER_TEST_SUITE_PID="$$" \
        bash "$FAKE_PLUGIN/bin/che-apple-mail-mcp-wrapper.sh" \
        > "$TEST_DIR/out.txt" 2> "$TEST_DIR/err.txt"
    echo $? > "$TEST_DIR/exit_code"
}
# No temporary file of ours.
no_temps() { ! ls -A "$TEST_HOME/bin" | grep -qE '\.(tmp|meta|sha|version|update-out|update-state|json|fallback-tried)\.[A-Za-z0-9]{6}$'; }
wait_until() { local _; for _ in $(seq 1 250); do eval "$1" && return 0; sleep 0.02; done; return 1; }
# The wrapper in the background, with a wait of $2 seconds for the update (#913). Prints nothing; the pid is in WRAPPER_PID.
start_wrapper() {
    local quick="$FAKE_PLUGIN/quick$1"; rm -rf "$quick"; mkdir -p "$quick"
    sed "s/^UPDATE_WAIT=20 /UPDATE_WAIT=$2 /" "$REAL_WRAPPER" > "$quick/che-apple-mail-mcp-wrapper.sh"
    HOME="$TEST_HOME" PATH="$RUN_PATH" WRAPPER_TEST_SCEN="$SCEN" WRAPPER_TEST_URL_LOG="$TEST_DIR/curl-urls.log" \
        bash "$quick/che-apple-mail-mcp-wrapper.sh" > "$TEST_DIR/out$1.txt" 2> "$TEST_DIR/err$1.txt" &
    WRAPPER_PID=$!
}
run_hook_now() { HOME="$TEST_HOME" PATH="$PATH" bash "$FAKE_PLUGIN/hooks/session-start.sh" > /dev/null 2> "$TEST_DIR/hook-err.txt" < /dev/null; }
binary_requests() { grep -c '/CheAppleMailMCP$' "$TEST_DIR/curl-urls.log"; }
reset_state() {
    : > "$TEST_DIR/curl-timeouts.log"
    : > "$TEST_DIR/curl-urls.log"
    rm -rf "$TEST_HOME" "$SCEN"
    mkdir -p "$TEST_HOME" "$SCEN"
    : > "$TEST_DIR/out.txt"; : > "$TEST_DIR/err.txt"
}
assert() {
    local name="$1" condition="$2"
    if eval "$condition"; then
        PASS=$((PASS+1)); printf "  PASS  %s\n" "$name"
    else
        FAIL=$((FAIL+1))
        FAIL_DETAIL="${FAIL_DETAIL}\n  FAIL  ${name}\n        cond: ${condition}\n        out: $(cat "$TEST_DIR/out.txt" 2>/dev/null)\n        err: $(cat "$TEST_DIR/err.txt" 2>/dev/null)"
        printf "  FAIL  %s\n" "$name"
    fi
}

# ============================================================
echo "Case 1: fresh install, pinned tag found, sha256 verified (asset-list URL)"
# ============================================================
reset_state
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes
write_mock_binary_content "MOCK-RUN-299"
write_matching_sha
run_wrapper
assert "exec'd installed binary" "grep -q MOCK-RUN-299 $TEST_DIR/out.txt"
assert "sidecar = actual tag" "[ \"\$(cat $SIDECAR)\" = 2.99.0 ]"
assert "runtime = actual" "grep -q '\"version_at_spawn\":\"2.99.0\"' $RUNTIME"
assert "degraded_pin empty" "grep -q '\"degraded_pin\":\"\"' $RUNTIME"
assert "no marker" "[ ! -f $MARKER ]"
assert "no unverified note" "! grep -q unverified $TEST_DIR/err.txt"
# #398 R2 (verified regression): unifying the curl calls behind one helper put
# the 18 MB binary on the metadata call's 30-second budget, so a
# normal-but-slow link could never finish a fresh install — it hard-failed
# with exit 1 and no MCP server at all. The mock ignores timeouts, so without
# these two asserts the whole suite is blind to it.
assert "binary download gets the long timeout, not the metadata one" "grep -q '^binary 1800$' $TEST_DIR/curl-timeouts.log"
assert "metadata calls keep the short timeout" "grep -q '^api_pinned 30$' $TEST_DIR/curl-timeouts.log"

# ============================================================
echo "Case 2: sha mismatch — refuse, keep old, marker guards re-download"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes
write_mock_binary_content "EVIL-RUN"
printf '0000000000000000000000000000000000000000000000000000000000000000\n' > "$SCEN/sha.body"
run_wrapper
assert "mismatch named" "grep -q 'sha256 MISMATCH' $TEST_DIR/err.txt"
assert "tampering is named as such, not as a generic failure" "grep -q 'may have been tampered with' $TEST_DIR/err.txt"
assert "old binary runs" "grep -q OLD-RUN-298 $TEST_DIR/out.txt"
assert "sidecar untouched" "[ \"\$(cat $SIDECAR)\" = 2.98.0 ]"
assert "runtime = old actual (#393)" "grep -q '\"version_at_spawn\":\"2.98.0\"' $RUNTIME"
assert "verify marker written" "grep -q '^2.99.0 .* verify' $MARKER"
assert "degraded_pin recorded" "grep -q '\"degraded_pin\":\"2.99.0\"' $RUNTIME"
assert "no stray tmp files" "! ls $TEST_HOME/bin/CheAppleMailMCP.tmp.* 2>/dev/null | grep -q ."
# spawn 2: marker suppresses the 18MB re-download loop
rm -rf "$SCEN"; mkdir -p "$SCEN"
: > "$TEST_DIR/out.txt"; : > "$TEST_DIR/err.txt"
run_wrapper
# The marker's third field (miss|verify) was written but never read, so a
# verification failure was reported as "unavailable upstream" (#398 R2).
assert "spawn2: no re-download (marker guard)" "grep -q 'failed sha256 verification' $TEST_DIR/err.txt"
assert "spawn2: does NOT misreport tampering as an upstream outage" "! grep -q 'was unavailable upstream' $TEST_DIR/err.txt"
assert "spawn2: old binary still runs" "grep -q OLD-RUN-298 $TEST_DIR/out.txt"

# ============================================================
echo "Case 3: release publishes no .sha256 (absent from asset list) — approved unverified path"
# ============================================================
reset_state
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" no
write_mock_binary_content "MOCK-RUN-299"
run_wrapper
assert "unverified disclosed" "grep -q 'publishes no .sha256' $TEST_DIR/err.txt"
assert "installed + runs" "grep -q MOCK-RUN-299 $TEST_DIR/out.txt"
assert "sidecar recorded" "[ \"\$(cat $SIDECAR)\" = 2.99.0 ]"

# ============================================================
echo "Case 4: sha asset EXISTS but fetch fails — verification failure, NOT unverified install"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes
write_mock_binary_content "MOCK-RUN-299"
printf '500\n' > "$SCEN/sha.code"
run_wrapper
assert "refuses unverified install" "grep -q 'refusing unverified install' $TEST_DIR/err.txt"
assert "old binary kept + runs" "grep -q OLD-RUN-298 $TEST_DIR/out.txt"
assert "NO marker (transient)" "[ ! -f $MARKER ]"
# spawn 2 with sha healthy: retry succeeds
rm -f "$SCEN/sha.code"; write_matching_sha
: > "$TEST_DIR/out.txt"; : > "$TEST_DIR/err.txt"
run_wrapper
assert "spawn2 retry installs" "grep -q MOCK-RUN-299 $TEST_DIR/out.txt"
assert "spawn2 sidecar updated" "[ \"\$(cat $SIDECAR)\" = 2.99.0 ]"

# ============================================================
echo "Case 5: binary download fails — keep old, runtime honest (#393)"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes
printf '404\n' > "$SCEN/binary.code"
printf '%064d\n' 0 > "$SCEN/sha.body"
run_wrapper
assert "download-failed warning" "grep -q 'download failed' $TEST_DIR/err.txt"
assert "old binary runs" "grep -q OLD-RUN-298 $TEST_DIR/out.txt"
assert "runtime = old actual (#393 core)" "grep -q '\"version_at_spawn\":\"2.98.0\"' $RUNTIME"

# ============================================================
echo "Case 6: pin definitively 404 — fallback to latest ONCE, marker + degraded_pin"
# ============================================================
reset_state
write_plugin_json "2.99.0"
printf '404\n' > "$SCEN/api_pinned.code"
write_api api_latest "3.0.0" yes
write_mock_binary_content "MOCK-RUN-300"
write_matching_sha
run_wrapper
assert "latest installed" "grep -q MOCK-RUN-300 $TEST_DIR/out.txt"
assert "sidecar = latest tag" "[ \"\$(cat $SIDECAR)\" = 3.0.0 ]"
assert "miss marker with epoch" "grep -q '^2.99.0 [0-9]* miss' $MARKER"
assert "degraded_pin = missing pin" "grep -q '\"degraded_pin\":\"2.99.0\"' $RUNTIME"
# spawn 2: zero network, guard message
rm -rf "$SCEN"; mkdir -p "$SCEN"
: > "$TEST_DIR/out.txt"; : > "$TEST_DIR/err.txt"
run_wrapper
assert "spawn2 guard note" "grep -q 'unavailable upstream' $TEST_DIR/err.txt"
assert "spawn2 runs installed" "grep -q MOCK-RUN-300 $TEST_DIR/out.txt"
assert "spawn2 degraded_pin persists" "grep -q '\"degraded_pin\":\"2.99.0\"' $RUNTIME"

# ============================================================
echo "Case 7: pin TRANSIENTLY unreachable + binary installed — keep installed, no marker, converge later (H1)"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
printf '503\n' > "$SCEN/api_pinned.code"
run_wrapper
assert "transient disclosed" "grep -q 'transient failure resolving pinned' $TEST_DIR/err.txt"
assert "keeps installed" "grep -q OLD-RUN-298 $TEST_DIR/out.txt"
assert "NO marker written" "[ ! -f $MARKER ]"
# #398 R2 (reproduced): stamping degraded_pin here made the hook suppress the
# kill, and the kill is the ONLY thing that makes Claude Code respawn us — so
# "will retry next spawn" became "never retries". Transient degradation must
# leave the field empty. See THE degraded_pin INVARIANT in the wrapper.
assert "degraded_pin EMPTY so the hook's kill can trigger the retry" "grep -q '\"degraded_pin\":\"\"' $RUNTIME"
# spawn 2: pinned healthy again -> converges to the pin (pre-patch parity)
rm -f "$SCEN/api_pinned.code"
write_api api_pinned "2.99.0" yes
write_mock_binary_content "MOCK-RUN-299"
write_matching_sha
: > "$TEST_DIR/out.txt"; : > "$TEST_DIR/err.txt"
run_wrapper
assert "spawn2 converges to pin (H1 fixed)" "grep -q MOCK-RUN-299 $TEST_DIR/out.txt"
assert "spawn2 sidecar = pin" "[ \"\$(cat $SIDECAR)\" = 2.99.0 ]"
assert "spawn2 degraded cleared" "grep -q '\"degraded_pin\":\"\"' $RUNTIME"

# ============================================================
echo "Case 8: pin transient + NO binary — latest fallback installs, no marker"
# ============================================================
reset_state
write_plugin_json "2.99.0"
printf '000\n' > "$SCEN/api_pinned.code"
write_api api_latest "3.0.0" yes
write_mock_binary_content "MOCK-RUN-300"
write_matching_sha
run_wrapper
assert "latest installed (must run something)" "grep -q MOCK-RUN-300 $TEST_DIR/out.txt"
assert "no marker on transient" "[ ! -f $MARKER ]"

# ============================================================
echo "Case 9: marker TTL expired — retry fires and converges, marker cleared"
# ============================================================
reset_state
seed_installed "OLD-RUN-300" "3.0.0"
write_plugin_json "2.99.0"
printf '2.99.0 %s miss\n' "$(( $(date +%s) - 172800 ))" > "$MARKER"
write_api api_pinned "2.99.0" yes
write_mock_binary_content "MOCK-RUN-299"
write_matching_sha
run_wrapper
assert "TTL-expired retry downloads pin" "grep -q MOCK-RUN-299 $TEST_DIR/out.txt"
assert "marker cleared on success" "[ ! -f $MARKER ]"
assert "sidecar = pin" "[ \"\$(cat $SIDECAR)\" = 2.99.0 ]"

# ============================================================
echo "Case 10: sidecar ABSENT + download fails — runtime says unknown, not the pin"
# ============================================================
reset_state
seed_installed "OLD-RUN-XXX" "NONE"
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes
printf '404\n' > "$SCEN/binary.code"
run_wrapper
assert "old binary still runs" "grep -q OLD-RUN-XXX $TEST_DIR/out.txt"
assert "runtime = unknown (not desired)" "grep -q '\"version_at_spawn\":\"unknown\"' $RUNTIME"

# ============================================================
echo "Case 11: legacy plugin.json without binary_version keeps DESIRED semantics (#73 trap)"
# ============================================================
reset_state
seed_installed "OLD-RUN-LEG" "1.0.0"
write_plugin_json_legacy "9.9.9"
printf '404\n' > "$SCEN/api_pinned.code"
printf '404\n' > "$SCEN/api_latest.code"
run_wrapper
assert "legacy: old binary runs" "grep -q OLD-RUN-LEG $TEST_DIR/out.txt"
assert "legacy: runtime = shell version (old semantics)" "grep -q '\"version_at_spawn\":\"9.9.9\"' $RUNTIME"

# ============================================================
echo "Case 12: hook honors degraded_pin — no kill loop; negative control still kills"
# ============================================================
reset_state
mkdir -p "$TEST_HOME/bin"
( exec -a CheAppleMailMCP-mock sleep 1000 ) >/dev/null 2>&1 &
MOCK_PID=$!
echo "$MOCK_PID" >> "$TEST_DIR/mock_pids"
sleep 0.2
write_plugin_json "2.99.0"
printf '{"pid":%d,"started_at":1,"version_at_spawn":"3.0.0","degraded_pin":"2.99.0"}\n' "$MOCK_PID" > "$RUNTIME"
# The runtime field alone is no longer sufficient evidence: the hook re-derives
# the decision from the marker, because the TTL that ends the degraded state is
# only ever evaluated by the wrapper — which cannot run again until a kill
# respawns it (#398 R2).
printf '2.99.0 %s miss\n' "$(date +%s)" > "$MARKER"
HOME="$TEST_HOME" "$FAKE_PLUGIN/hooks/session-start.sh" 2> "$TEST_DIR/err.txt"
HOOK_EXIT=$?
assert "hook exits 0" "[ \"\$HOOK_EXIT\" = 0 ]"
assert "degraded note printed" "grep -q 'degraded mode' $TEST_DIR/err.txt"
assert "no kill message" "! grep -q 'Killing stale' $TEST_DIR/err.txt"
assert "PID survives" "ps -p $MOCK_PID -o pid= >/dev/null 2>&1"
# negative control: same mismatch WITHOUT degraded_pin -> kill fires
printf '{"pid":%d,"started_at":1,"version_at_spawn":"2.98.0","degraded_pin":""}\n' "$MOCK_PID" > "$RUNTIME"
: > "$TEST_DIR/err.txt"
HOME="$TEST_HOME" "$FAKE_PLUGIN/hooks/session-start.sh" 2> "$TEST_DIR/err.txt"
sleep 0.5
assert "control: kill fires without degraded_pin" "grep -q 'Killing stale' $TEST_DIR/err.txt"
assert "control: PID killed" "! ps -p $MOCK_PID -o pid= >/dev/null 2>&1"

# ============================================================
echo "Case 13 (#398 R2): an EXPIRED marker lifts the hook's suppression"
# ============================================================
# Codex R2 HIGH: the hook trusted degraded_pin unconditionally, so at TTL+1h it
# still suppressed the kill -> the wrapper never re-ran -> the TTL it was
# waiting for was never evaluated. Permanently degraded, and deleting the
# marker by hand did not help either because nothing consulted it.
reset_state
mkdir -p "$TEST_HOME/bin"
( exec -a CheAppleMailMCP-mock sleep 1000 ) >/dev/null 2>&1 &
MOCK_PID=$!
echo "$MOCK_PID" >> "$TEST_DIR/mock_pids"
sleep 0.2
write_plugin_json "2.99.0"
printf '{"pid":%d,"started_at":1,"version_at_spawn":"3.0.0","degraded_pin":"2.99.0"}\n' "$MOCK_PID" > "$RUNTIME"
printf '2.99.0 %s miss\n' "$(( $(date +%s) - 172800 ))" > "$MARKER"   # 48h old
: > "$TEST_DIR/err.txt"
HOME="$TEST_HOME" "$FAKE_PLUGIN/hooks/session-start.sh" 2> "$TEST_DIR/err.txt"
sleep 0.5
assert "expired marker: kill fires so the pin gets retried" "grep -q 'Killing stale' $TEST_DIR/err.txt"
assert "expired marker: no degraded note" "! grep -q 'degraded mode' $TEST_DIR/err.txt"
kill -KILL "$MOCK_PID" 2>/dev/null || true

# ============================================================
echo "Case 14 (#398 R2): a hand-deleted marker lifts the suppression immediately"
# ============================================================
reset_state
mkdir -p "$TEST_HOME/bin"
( exec -a CheAppleMailMCP-mock sleep 1000 ) >/dev/null 2>&1 &
MOCK_PID=$!
echo "$MOCK_PID" >> "$TEST_DIR/mock_pids"
sleep 0.2
write_plugin_json "2.99.0"
printf '{"pid":%d,"started_at":1,"version_at_spawn":"3.0.0","degraded_pin":"2.99.0"}\n' "$MOCK_PID" > "$RUNTIME"
rm -f "$MARKER"     # the escape hatch the message advertises
: > "$TEST_DIR/err.txt"
HOME="$TEST_HOME" "$FAKE_PLUGIN/hooks/session-start.sh" 2> "$TEST_DIR/err.txt"
sleep 0.5
assert "rm marker: the documented escape hatch actually works" "grep -q 'Killing stale' $TEST_DIR/err.txt"
kill -KILL "$MOCK_PID" 2>/dev/null || true

# ============================================================
echo "Case 15 (#398 R2): MINIFIED API JSON still selects the right asset"
# ============================================================
# The old parser was line-based with a greedy sed, so a single-line response
# returned the LAST url on the line. Nothing in the GitHub API contract
# promises pretty-printing; round 1 reshaped the FIXTURE to fit the parser
# instead of hardening it.
reset_state
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes compact
write_mock_binary_content "MOCK-RUN-COMPACT"
write_matching_sha
run_wrapper
assert "compact JSON: the BINARY asset was installed, not the .sha256 or the zipball" "grep -q MOCK-RUN-COMPACT $TEST_DIR/out.txt"
assert "compact JSON: verified, not silently unverified" "grep -q 'sha256 verified' $TEST_DIR/err.txt"
assert "compact JSON: sidecar = pin" "[ \"\$(cat $SIDECAR)\" = 2.99.0 ]"

# ============================================================
echo "Case 16 (#398 R2): an asset URL on a foreign host is refused"
# ============================================================
# asset_url pins host+path to this repo's own release downloads, so a spoofed
# or tampered API body cannot redirect the install elsewhere.
reset_state
write_plugin_json "2.99.0"
{
    printf '{"assets": [\n'
    printf '  {"name": "CheAppleMailMCP", "browser_download_url": "https://evil.example.com/releases/download/v2.99.0/CheAppleMailMCP"}\n'
    printf ']}\n'
} > "$SCEN/api_pinned.body"
write_mock_binary_content "EVIL-HOST-RUN"
run_wrapper
assert "foreign host: nothing installed" "! grep -q EVIL-HOST-RUN $TEST_DIR/out.txt"
assert "foreign host: refused with a reason" "grep -q 'no download URL found' $TEST_DIR/err.txt"

# ============================================================
echo "Case 17 (#398 R2): digest published + no hash tool = refuse, not install"
# ============================================================
# #392's whole point. Round 1 treated "this machine cannot hash" the same as
# "this release has no digest" and installed anyway.
reset_state
NOHASH="$TEST_DIR/nohash-shim"
mkdir -p "$NOHASH"
ln -sf "$SHIM/curl" "$NOHASH/curl"
# cp is used by the mock curl itself — omitting it made the shim silently
# thinner than intended and the wrapper failed for the WRONG reason (it could
# not read the API body at all), which would have passed this case's negative
# asserts while testing nothing. Same shape as #399's make_shim_without gap.
for tool in grep sed awk mktemp date tr head cut cp mv rm chmod mkdir cat ls dirname printf sleep; do
    src=$(command -v "$tool" 2>/dev/null) || continue
    case "$src" in /*) ln -sf "$src" "$NOHASH/$tool" 2>/dev/null ;; esac
done
if ( PATH="$NOHASH"; command -v shasum >/dev/null 2>&1 || command -v openssl >/dev/null 2>&1 )    || ! ( PATH="$NOHASH"; command -v curl >/dev/null 2>&1 && command -v cp >/dev/null 2>&1 ); then
    echo "  SKIP  Case 17: could not build a usable hash-tool-free PATH" >&2
else
    write_plugin_json "2.99.0"
    write_api api_pinned "2.99.0" yes
    write_mock_binary_content "MOCK-NOHASH"
    printf '%064d\n' 0 > "$SCEN/sha.body"
    : > "$TEST_DIR/out.txt"; : > "$TEST_DIR/err.txt"
    HOME="$TEST_HOME" WRAPPER_TEST_SCEN="$SCEN" PATH="$NOHASH" WRAPPER_TEST_TIMEOUT_LOG="$TEST_DIR/curl-timeouts.log" \
        "$FAKE_PLUGIN/bin/che-apple-mail-mcp-wrapper.sh" \
        > "$TEST_DIR/out.txt" 2> "$TEST_DIR/err.txt" || true
    assert "no hash tool: no binary request" "! grep -q '^binary ' $TEST_DIR/curl-timeouts.log"
    assert "no hash tool: refused" "grep -q 'no sha256 tool' $TEST_DIR/err.txt"
    assert "no hash tool: nothing installed" "! grep -q MOCK-NOHASH $TEST_DIR/out.txt"
    assert "no hash tool: did NOT claim an unverified install" "! grep -q 'installing unverified' $TEST_DIR/err.txt"
fi

# ============================================================
echo "Case 18 (#398 R2): a corrupt marker is ignored, not fatal"
# ============================================================
# The epoch went straight into bash arithmetic, where `a[\$(cmd)]` is evaluated
# as a command, and a non-numeric value aborted the wrapper under set -u.
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes
write_mock_binary_content "MOCK-RUN-299"
write_matching_sha
# The payload must contain NO whitespace and no backslash escape: `read -r a b c`
# splits the line on whitespace, so a spaced payload lands in three fields and
# never reaches arithmetic at all — which is how the first version of this case
# passed while testing nothing (caught by mutation-testing this suite against a
# wrapper with its epoch validation removed). ${IFS} is literal text to `read`
# and becomes a space only when the arithmetic evaluator runs the substitution.
printf '2.99.0 a[$(touch${IFS}%s/PWNED)] miss\n' "$TEST_DIR" > "$MARKER"
run_wrapper
assert "corrupt marker: no command executed from it" "[ ! -f $TEST_DIR/PWNED ]"
assert "corrupt marker: no raw bash arithmetic error leaked" "! grep -qiE 'syntax error|arithmetic' $TEST_DIR/err.txt"
assert "corrupt marker: wrapper still converges" "grep -q MOCK-RUN-299 $TEST_DIR/out.txt"

# ============================================================
echo "Case 19 (#398 R2): temps do not leak, and the installed mode is 755"
# ============================================================
reset_state
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes
write_mock_binary_content "MOCK-RUN-299"
write_matching_sha
run_wrapper
assert "no leaked binary temps" "! ls $TEST_HOME/bin/CheAppleMailMCP.tmp.* 2>/dev/null | grep -q ."
assert "no leaked meta/sha temps" "! ls $TEST_HOME/bin/.CheAppleMailMCP.meta.* $TEST_HOME/bin/.CheAppleMailMCP.sha.* 2>/dev/null | grep -q ."
assert "installed mode is 755" "[ \"\$(stat -f '%Lp' $TEST_HOME/bin/CheAppleMailMCP)\" = 755 ]"

# ============================================================
echo "Case 20 (#398 R3): dot-segment in the asset URL is refused"
# ============================================================
# Round 2 "pinned" the host with a string-prefix compare. Round 3 proved that
# is not a pin: curl NORMALISES the path before requesting, so a URL that
# starts with the right prefix can resolve anywhere on github.com. Verified
# with curl -w '%{url_effective}':
#   .../che-apple-mail-mcp/releases/download/../../../../attacker-org/evil-repo/releases/download/v1/CheAppleMailMCP
#   -> https://github.com/attacker-org/evil-repo/releases/download/v1/CheAppleMailMCP
# And because the .sha256 is selected by the SAME rule it comes from the same
# attacker path, so verification passes and the wrapper prints "sha256 verified"
# while exec'ing someone else's binary.
reset_state
write_plugin_json "2.99.0"
# Two payloads, because they are stopped by DIFFERENT checks and the first
# version of this case only exercised one of them (mutation-testing caught it:
# deleting is_dot_segment left the suite fully green).
#
#   (a) many components  -> stopped by the "exactly two path components" regex
#   (b) exactly two, one of which is `..` -> regex ACCEPTS it; only
#       is_dot_segment stops it. Verified with curl -w '%{url_effective}':
#       .../releases/download/../CheAppleMailMCP
#         -> https://github.com/PsychQuant/che-apple-mail-mcp/releases/CheAppleMailMCP
{
    printf '{"assets": [\n'
    printf '  {"name": "CheAppleMailMCP", "browser_download_url": "%s/../../../../attacker-org/evil-repo/releases/download/v1/CheAppleMailMCP"}\n' "$DL_PREFIX"
    printf ']}\n'
} > "$SCEN/api_pinned.body"
write_mock_binary_content "DOTSEG-PWNED"
run_wrapper
assert "dot-segment (many components): nothing installed" "! grep -q DOTSEG-PWNED $TEST_DIR/out.txt"
assert "dot-segment (many components): refused" "grep -q 'no download URL found' $TEST_DIR/err.txt"

reset_state
write_plugin_json "2.99.0"
{
    printf '{"assets": [\n'
    printf '  {"name": "CheAppleMailMCP", "browser_download_url": "%s/../CheAppleMailMCP"}\n' "$DL_PREFIX"
    printf ']}\n'
} > "$SCEN/api_pinned.body"
write_mock_binary_content "DOTSEG2-PWNED"
run_wrapper
assert "dot-segment (regex-shaped): nothing installed" "! grep -q DOTSEG2-PWNED $TEST_DIR/out.txt"
assert "dot-segment (regex-shaped): refused" "grep -q 'no download URL found' $TEST_DIR/err.txt"

# ============================================================
echo "Case 21 (#398 R3): a #fragment cannot satisfy the basename check"
# ============================================================
# curl drops the fragment before the request, so `${u##*/}` sees
# CheAppleMailMCP while the server is asked for `other-asset`.
reset_state
write_plugin_json "2.99.0"
{
    printf '{"assets": [\n'
    printf '  {"name": "CheAppleMailMCP", "browser_download_url": "%s/v2.99.0/other-asset#/CheAppleMailMCP"}\n' "$DL_PREFIX"
    printf ']}\n'
} > "$SCEN/api_pinned.body"
write_mock_binary_content "FRAG-PWNED"
run_wrapper
assert "fragment: nothing installed" "! grep -q FRAG-PWNED $TEST_DIR/out.txt"
assert "fragment: refused" "grep -q 'no download URL found' $TEST_DIR/err.txt"

# ============================================================
echo "Case 22 (#398 R3): an error PAGE on the no-digest path is refused"
# ============================================================
# This is an explicit acceptance item of #392's own diagnosis ("--fail 擋錯誤頁")
# that had NO test: Case 5 exercises the HTTP-status gate (404), never the
# body-shape gate. Removing looks_like_html entirely left the suite fully green.
reset_state
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" no          # no .sha256 -> the unverified path
printf '<!DOCTYPE html>\n<html><body>504 Gateway Timeout</body></html>\n' > "$SCEN/binary.body"
run_wrapper
assert "html body: refused, not chmod+exec'd" "grep -q 'HTML page, not a binary' $TEST_DIR/err.txt"
assert "html body: nothing claimed as installed" "! grep -q 'installed v' $TEST_DIR/err.txt"

# ============================================================
echo "Case 23 (#398 R3): a stale marker for a DIFFERENT pin is cleared"
# ============================================================
# Every other case writes marker pin == plugin pin (2.99.0), so the
# clearing branch was never entered; deleting it left the suite green.
# The installed version ALREADY equals the pin, so no download happens and the
# post-install `rm -f` never runs. Only the pre-clearing branch can remove the
# marker here. The first version of this case had installed != pin, so the
# success path cleared the marker either way and deleting the branch under test
# left the suite green (caught by mutation-testing).
reset_state
seed_installed "MOCK-RUN-299" "2.99.0"
write_plugin_json "2.99.0"
printf '2.50.0 %s miss\n' "$(date +%s)" > "$MARKER"   # marker for a pin we no longer want
run_wrapper
assert "no download needed (already at the pin)" "grep -q MOCK-RUN-299 $TEST_DIR/out.txt"
assert "stale marker for another pin was cleared" "[ ! -f $MARKER ]"

# ============================================================
echo "Case 24 (#398 R3): a FUTURE-dated marker epoch cannot suppress forever"
# ============================================================
# Clock skew or a hand-edit could park the epoch years ahead; without the
# guard the TTL comparison never lapses.
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
printf '2.99.0 %s miss\n' "$(( $(date +%s) + 315360000 ))" > "$MARKER"   # +10 years
write_api api_pinned "2.99.0" yes
write_mock_binary_content "MOCK-RUN-299"
write_matching_sha
run_wrapper
assert "future epoch ignored: the pin was retried" "grep -q MOCK-RUN-299 $TEST_DIR/out.txt"
assert "future epoch: converged to the pin" "[ \"\$(cat $SIDECAR)\" = 2.99.0 ]"

# ============================================================
echo "Case 25 (#398 R3): SemVer build metadata survives into runtime state"
# ============================================================
# Round 1 used `tr -cd` on the version token, which silently DROPPED `+build`;
# the hook then compared the mangled value against the raw plugin.json value,
# so they could never match again. No test used such a version.
reset_state
write_plugin_json "2.99.0+build.7"
write_api api_pinned "2.99.0+build.7" yes
write_mock_binary_content "MOCK-BUILDMETA"
write_matching_sha
run_wrapper
assert "build metadata: installed" "grep -q MOCK-BUILDMETA $TEST_DIR/out.txt"
assert "build metadata preserved in runtime state (not stripped)" "grep -q '\"version_at_spawn\":\"2.99.0+build.7\"' $RUNTIME"

# ============================================================
echo "Case 26 (#398 R3): a present-but-BROKEN shasum falls through to openssl"
# ============================================================
# Case 17 removes both tools. The fix was written for the other scenario --
# shasum exists but fails (Apple is sunsetting its perl runtime) -- and round 1
# dispatched on `command -v shasum` alone, so openssl was structurally
# unreachable and the caller reported "no sha256 tool available".
reset_state
BROKEN="$TEST_DIR/broken-shasum"
mkdir -p "$BROKEN"
printf '#!/bin/sh
exit 1
' > "$BROKEN/shasum"      # present, always fails
chmod +x "$BROKEN/shasum"
if ! command -v openssl >/dev/null 2>&1; then
    echo "  SKIP  Case 26: openssl not available to fall through to" >&2
else
    write_plugin_json "2.99.0"
    write_api api_pinned "2.99.0" yes
    write_mock_binary_content "MOCK-OPENSSL"
    openssl dgst -sha256 -r "$SCEN/binary.body" | awk '{print $1}' > "$SCEN/sha.body"
    : > "$TEST_DIR/out.txt"; : > "$TEST_DIR/err.txt"
    HOME="$TEST_HOME" PATH="$BROKEN:$RUN_PATH" WRAPPER_TEST_SCEN="$SCEN" \
        WRAPPER_TEST_TIMEOUT_LOG="$TEST_DIR/curl-timeouts.log" \
        "$FAKE_PLUGIN/bin/che-apple-mail-mcp-wrapper.sh" \
        > "$TEST_DIR/out.txt" 2> "$TEST_DIR/err.txt" || true
    assert "broken shasum: openssl fallback reached, install verified" "grep -q 'sha256 verified' $TEST_DIR/err.txt"
    assert "broken shasum: did NOT report 'no sha256 tool'" "! grep -q 'no sha256 tool' $TEST_DIR/err.txt"
fi

# ============================================================
echo "Case 27 (#398 R3): the hook names a VERIFY marker as possible tampering"
# ============================================================
# Cases 12/13/14 all write `miss` markers, so the hook's verify branch --
# the one that distinguishes a digest mismatch from an upstream outage --
# was never executed.
reset_state
mkdir -p "$TEST_HOME/bin"
( exec -a CheAppleMailMCP-mock sleep 1000 ) >/dev/null 2>&1 &
MOCK_PID=$!
echo "$MOCK_PID" >> "$TEST_DIR/mock_pids"
sleep 0.2
write_plugin_json "2.99.0"
printf '{"pid":%d,"started_at":1,"version_at_spawn":"3.0.0","degraded_pin":"2.99.0"}\n' "$MOCK_PID" > "$RUNTIME"
printf '2.99.0 %s verify\n' "$(date +%s)" > "$MARKER"
: > "$TEST_DIR/err.txt"
HOME="$TEST_HOME" "$FAKE_PLUGIN/hooks/session-start.sh" 2> "$TEST_DIR/err.txt"
assert "verify marker: hook names it as a verification failure" "grep -q 'failed sha256 verification' $TEST_DIR/err.txt"
assert "verify marker: does NOT call it an upstream outage" "! grep -q 'unavailable upstream' $TEST_DIR/err.txt"
printf '2.99.0 %s miss-verify\n' "$(date +%s)" > "$MARKER"
HOME="$TEST_HOME" "$FAKE_PLUGIN/hooks/session-start.sh" 2> "$TEST_DIR/err.txt"
assert "fallback verify marker: hook preserves both causes" "grep -q 'unavailable upstream; fallback failed sha256 verification' $TEST_DIR/err.txt"
kill -KILL "$MOCK_PID" 2>/dev/null || true

# ============================================================
echo "Case 28 (#398 R3): no bash-4-only syntax in shipped scripts"
# ============================================================
# The shebang is /bin/bash, which on macOS is 3.2. `${x,,}`, declare -A,
# mapfile and friends PARSE fine there (so `bash -n` is clean) and fail at
# expansion time. Round 3 shipped exactly that and the suite went 0/76 with a
# failure that looked like a logic bug. Grep the class, ignoring comments.
BASH4_HITS=0
for f in "$FAKE_PLUGIN/bin/che-apple-mail-mcp-wrapper.sh" "$FAKE_PLUGIN/hooks/session-start.sh"; do
    stripped=$(sed 's/[[:space:]]*#.*$//' "$f")
    if printf '%s' "$stripped" | grep -qE '\$\{[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?[,^]{1,2}\}|declare[[:space:]]+-A|local[[:space:]]+-A|\b(mapfile|readarray)\b'; then
        BASH4_HITS=$((BASH4_HITS + 1))
        echo "    bash-4 construct in $f" >&2
    fi
done
assert "shipped scripts are bash-3.2 clean" "[ $BASH4_HITS -eq 0 ]"


# ============================================================
echo "Case 29: advertised checksum with invalid URL is not an absent checksum"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes
sed 's|https://github.com/PsychQuant/che-apple-mail-mcp/releases/download/v2.99.0/CheAppleMailMCP.sha256|https://example.invalid/checksum.sha256|' "$SCEN/api_pinned.body" > "$SCEN/invalid.body"
mv "$SCEN/invalid.body" "$SCEN/api_pinned.body"
write_mock_binary_content "UNVERIFIED-NEW"
run_wrapper
assert "invalid digest URL avoids binary request" "! grep -q '^binary ' $TEST_DIR/curl-timeouts.log"
assert "invalid digest URL retains old executable" "grep -q OLD-RUN-298 $TEST_DIR/out.txt"
assert "invalid digest URL never claims no published digest" "! grep -q 'publishes no .sha256' $TEST_DIR/err.txt"

# ============================================================
echo "Case 30: overflowing marker epoch does not suppress retry"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
printf '2.99.0 9223372036854775808 miss\n' > "$MARKER"
write_api api_pinned "2.99.0" yes
write_mock_binary_content "MOCK-RUN-299"
write_matching_sha
run_wrapper
assert "overflow epoch cannot pin old binary" "grep -q MOCK-RUN-299 $TEST_DIR/out.txt"

# ============================================================
echo "Case 31: sidecar failure cannot report old metadata for a new binary"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes
write_mock_binary_content "MOCK-RUN-299"
write_matching_sha
cat > "$SHIM/mktemp" <<'EOF_MKTEMP'
#!/bin/bash
case "$1" in *.version.*) exit 1 ;; esac
exec /usr/bin/mktemp "$@"
EOF_MKTEMP
chmod +x "$SHIM/mktemp"
run_wrapper
rm -f "$SHIM/mktemp"
assert "new executable is installed" "grep -q MOCK-RUN-299 $TEST_DIR/out.txt"
assert "failed sidecar update reports unknown instead of stale old version" "grep -q '\"version_at_spawn\":\"unknown\"' $RUNTIME"
assert "failed sidecar update is disclosed" "grep -q 'sidecar' $TEST_DIR/err.txt"


# ============================================================
echo "Case 32: real JSON escaping and null fields are accepted"
# ============================================================
reset_state
write_plugin_json "2.99.0"
printf '%s\n' '{"body":null,"assets":[{"name":"CheAppleMailMCP","label":null,"browser_download_url":"https:\/\/github.com\/PsychQuant\/che-apple-mail-mcp\/releases\/download\/v2.99.0\/CheAppleMailMCP"},{"name":"CheAppleMailMCP.sha256","browser_download_url":"https:\/\/github.com\/PsychQuant\/che-apple-mail-mcp\/releases\/download\/v2.99.0\/CheAppleMailMCP.sha256"}]}' > "$SCEN/api_pinned.body"
write_mock_binary_content "JSON-RUN-299"
write_matching_sha
run_wrapper
assert "escaped JSON URL installs verified binary" "grep -q JSON-RUN-299 $TEST_DIR/out.txt && grep -q 'sha256 verified' $TEST_DIR/err.txt"

# ============================================================
echo "Case 33: invalid metadata does not mean checksum absent or pin missing"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
printf '%s\n' '{"assets":[' > "$SCEN/api_pinned.body"
run_wrapper
assert "malformed metadata keeps old binary" "grep -q OLD-RUN-298 $TEST_DIR/out.txt"
assert "malformed metadata never creates a definitive-miss marker" "[ ! -f $MARKER ]"

# ============================================================
echo "Case 34: leading-zero marker epoch uses decimal arithmetic"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
printf '2.99.0 0%s miss\n' "$(date +%s)" > "$MARKER"
run_wrapper
assert "decimal marker remains live without arithmetic errors" "grep -q 'unavailable upstream' $TEST_DIR/err.txt && ! grep -q 'value too great' $TEST_DIR/err.txt"
assert "live decimal marker avoids network" "[ ! -s $TEST_DIR/curl-timeouts.log ]"

# ============================================================
echo "Case 35: hook rejects overflow and accepts decimal leading zeros"
# ============================================================
reset_state
mkdir -p "$TEST_HOME/bin"
( exec -a CheAppleMailMCP-mock sleep 1000 ) >/dev/null 2>&1 &
MOCK_PID=$!
echo "$MOCK_PID" >> "$TEST_DIR/mock_pids"
sleep 0.2
write_plugin_json "2.99.0"
printf '{"pid":%d,"started_at":1,"version_at_spawn":"2.98.0","degraded_pin":"2.99.0"}\n' "$MOCK_PID" > "$RUNTIME"
printf '2.99.0 0%s miss\n' "$(date +%s)" > "$MARKER"
HOME="$TEST_HOME" "$FAKE_PLUGIN/hooks/session-start.sh" 2> "$TEST_DIR/err.txt"
assert "hook accepts live decimal epoch" "grep -q 'not killing' $TEST_DIR/err.txt && ps -p $MOCK_PID -o pid= >/dev/null 2>&1"
printf '2.99.0 9223372036854775808 miss\n' > "$MARKER"
HOME="$TEST_HOME" "$FAKE_PLUGIN/hooks/session-start.sh" 2> "$TEST_DIR/err.txt"
assert "overflow cannot suppress hook retry" "grep -q 'Killing stale' $TEST_DIR/err.txt"

# ============================================================
echo "Case 36: SIGTERM ends the wrapper without exec, and the update is finished without it (#913)"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes
write_mock_binary_content "MOCK-RUN-299"
write_matching_sha
: > "$SCEN/pause-download"
HOME="$TEST_HOME" PATH="$RUN_PATH" WRAPPER_TEST_SCEN="$SCEN" \
    bash "$FAKE_PLUGIN/bin/che-apple-mail-mcp-wrapper.sh" > "$TEST_DIR/out.txt" 2> "$TEST_DIR/err.txt" &
WRAPPER_PID=$!
for _ in $(seq 1 250); do [ -f "$SCEN/download-ready" ] && break; sleep 0.02; done
assert "cancel fixture reached binary download" "[ -f $SCEN/download-ready ]"
kill -TERM "$WRAPPER_PID" 2>/dev/null || true
: > "$SCEN/release-download"
wait "$WRAPPER_PID"
CANCEL_EXIT=$?
assert "cancel returns SIGTERM status" "[ $CANCEL_EXIT -eq 143 ]"
assert "cancel does not exec any binary or publish runtime" "[ ! -s $TEST_DIR/out.txt ] && [ ! -e $RUNTIME ]"
wait_until "grep -q 2.99.0 $SIDECAR && no_temps"
assert "the update went on, was installed and left no temp files" "grep -q MOCK-RUN-299 $TEST_HOME/bin/CheAppleMailMCP && grep -q 2.99.0 $SIDECAR && no_temps"


# ============================================================
echo "Case 37: sidecar rename failure is disclosed and never preserves stale metadata"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes
write_mock_binary_content "MOCK-RUN-299"
write_matching_sha
cat > "$SHIM/mv" <<'EOF_MV'
#!/bin/bash
case "$2" in *.CheAppleMailMCP.version) exit 1 ;; esac
exec /bin/mv "$@"
EOF_MV
chmod +x "$SHIM/mv"
run_wrapper
rm -f "$SHIM/mv"
assert "sidecar rename failure still runs the installed executable" "grep -q MOCK-RUN-299 $TEST_DIR/out.txt"
assert "sidecar rename failure reports unknown" "grep -q '\"version_at_spawn\":\"unknown\"' $RUNTIME"
assert "old sidecar is removed when possible" "[ ! -e $SIDECAR ]"
: > "$TEST_DIR/curl-urls.log"; run_wrapper
assert "the next start knows the version without it (#913)" "grep -q MOCK-RUN-299 $TEST_DIR/out.txt && [ ! -s $TEST_DIR/curl-urls.log ]"

# ============================================================
echo "Case 38: runtime rename failure does not leak its temp file"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.98.0"
cat > "$SHIM/mv" <<'EOF_MV'
#!/bin/bash
case "$2" in *.CheAppleMailMCP.runtime.json) exit 1 ;; esac
exec /bin/mv "$@"
EOF_MV
chmod +x "$SHIM/mv"
run_wrapper
rm -f "$SHIM/mv"
assert "runtime metadata failure does not block spawn" "grep -q OLD-RUN-298 $TEST_DIR/out.txt"
assert "runtime temp is cleaned" "! find $TEST_HOME/bin -name '*.runtime.json.*' | grep -q ."


# ============================================================
echo "Case 39: stale sidecar cannot be trusted when replacement AND removal fail"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes
write_mock_binary_content "MOCK-RUN-299"
write_matching_sha
cat > "$SHIM/mv" <<'EOF_MV'
#!/bin/bash
case "$2" in *.CheAppleMailMCP.version) exit 1 ;; esac
exec /bin/mv "$@"
EOF_MV
cat > "$SHIM/rm" <<'EOF_RM'
#!/bin/bash
for arg in "$@"; do case "$arg" in *.CheAppleMailMCP.version) exit 1 ;; esac; done
exec /bin/rm "$@"
EOF_RM
chmod +x "$SHIM/mv" "$SHIM/rm"
run_wrapper
rm -f "$SHIM/mv" "$SHIM/rm"
assert "fixture left stale sidecar in place" "[ \"\$(cat $SIDECAR)\" = 2.98.0 ]"
assert "runtime ignores known-stale sidecar" "grep -q '\"version_at_spawn\":\"unknown\"' $RUNTIME"

# ============================================================
echo "Case 40: failed marker write cannot claim a backed degraded pin"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
printf '404\n' > "$SCEN/api_pinned.code"
write_api api_latest "3.0.0" yes
write_mock_binary_content "MOCK-RUN-300"
write_matching_sha
mkdir "$MARKER"
run_wrapper
assert "marker fixture prevents a marker file" "[ -d $MARKER ]"
assert "failed marker publication leaves degraded_pin empty" "grep -q '\"degraded_pin\":\"\"' $RUNTIME"


# ============================================================
echo "Case 41: encoded build metadata stays a logical version"
# ============================================================
reset_state
write_plugin_json "2.99.0+build.7"
write_api api_pinned "2.99.0%2Bbuild.7" yes
write_mock_binary_content "ENCODED-BUILD"
write_matching_sha
run_wrapper
assert "percent-encoded build metadata is decoded for sidecar/runtime" "[ \"\$(cat $SIDECAR)\" = 2.99.0+build.7 ] && grep -q '\"version_at_spawn\":\"2.99.0+build.7\"' $RUNTIME"

# ============================================================
echo "Case 42: encoded separators cannot smuggle a traversal path"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
write_api api_pinned "%2e%2e%2f%2e%2e%2fother" no
write_mock_binary_content "BAD-ENCODED-PATH"
run_wrapper
assert "encoded traversal URL never replaces the installed binary" "grep -q OLD-RUN-298 $TEST_DIR/out.txt"

# ============================================================
echo "Case 43: unusable digest avoids full binary download and retries later"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes
write_mock_binary_content "MOCK-RUN-299"
printf 'malformed-digest\n' > "$SCEN/sha.body"
run_wrapper
assert "unusable digest avoids binary request" "! grep -q '^binary ' $TEST_DIR/curl-timeouts.log"
assert "digest failure retains old binary without suppressing retry" "grep -q OLD-RUN-298 $TEST_DIR/out.txt && [ ! -f $MARKER ]"
write_matching_sha
run_wrapper
assert "repaired digest allows next spawn to install" "grep -q MOCK-RUN-299 $TEST_DIR/out.txt"

# ============================================================
echo "Case 44: fallback mismatch is attributed to missing pin"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
printf '404\n' > "$SCEN/api_pinned.code"
write_api api_latest "3.0.0" yes
write_mock_binary_content "BAD-LATEST"
printf '%064d\n' 0 > "$SCEN/sha.body"
run_wrapper
assert "fallback mismatch retains old binary" "grep -q OLD-RUN-298 $TEST_DIR/out.txt"
assert "fallback mismatch marker preserves both causes" "grep -q '^2.99.0 [0-9]* miss-verify$' $MARKER"
run_wrapper
assert "later launch retains fallback tampering warning" "grep -q 'fallback failed sha256 verification' $TEST_DIR/err.txt"

# ============================================================
echo "Case 45: native report breaks a persistent binary/sidecar mismatch"
# ============================================================
# Final state of an interleaved install: binary B was installed last, but A
# wrote its sidecar last. First launch of B reports its actual compiled version.
reset_state
seed_installed "UNUSED" "2.99.0"
write_plugin_json "2.99.0"
cat > "$TEST_HOME/bin/CheAppleMailMCP" <<'NATIVE_FIXTURE'
#!/bin/bash
printf '{"pid":%d,"started_at":1,"version_at_spawn":"2.98.0","version_source":"binary","degraded_pin":""}\n' "$$" > "$HOME/bin/.CheAppleMailMCP.runtime.json"
echo CONCURRENT-B
NATIVE_FIXTURE
run_wrapper
assert "mismatched image B really launched and published" "grep -q CONCURRENT-B $TEST_DIR/out.txt && grep -q 'version_source' $RUNTIME"
write_api api_pinned "2.99.0" yes
cat > "$SCEN/binary.body" <<'NATIVE_RECOVERED'
#!/bin/bash
printf '{"pid":%d,"started_at":1,"version_at_spawn":"2.99.0","version_source":"binary","degraded_pin":""}\n' "$$" > "$HOME/bin/.CheAppleMailMCP.runtime.json"
echo RECOVERED-A
NATIVE_RECOVERED
write_matching_sha
run_wrapper
assert "next spawn repairs mismatched image despite matching sidecar" "grep -q RECOVERED-A $TEST_DIR/out.txt"
: > "$TEST_DIR/curl-timeouts.log"
run_wrapper
assert "repaired image retains native version source" "grep -q '\"version_source\":\"binary\"' $RUNTIME"
assert "repaired installation does not redownload on third spawn" "grep -q RECOVERED-A $TEST_DIR/out.txt && [ ! -s $TEST_DIR/curl-timeouts.log ]"

# ============================================================
echo "Case 46: definitive misses back off while transient latest failure recovers"
# ============================================================
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
printf '404\n' > "$SCEN/api_pinned.code"
printf '404\n' > "$SCEN/api_latest.code"
run_wrapper
assert "both releases missing writes bounded miss marker" "grep -q '^2.99.0 [0-9]* miss' $MARKER"
: > "$TEST_DIR/curl-timeouts.log"
run_wrapper
assert "second definitive-miss spawn skips network" "[ ! -s $TEST_DIR/curl-timeouts.log ] && grep -q OLD-RUN-298 $TEST_DIR/out.txt"
reset_state
seed_installed "OLD-RUN-298" "2.98.0"
write_plugin_json "2.99.0"
printf '404\n' > "$SCEN/api_pinned.code"
printf '503\n' > "$SCEN/api_latest.code"
run_wrapper
assert "latest transient failure remains retryable" "[ ! -f $MARKER ]"
rm "$SCEN/api_latest.code"
write_api api_latest "3.0.0" yes
write_mock_binary_content "RECOVERED-LATEST"
write_matching_sha
run_wrapper
assert "latest recovers on next spawn" "grep -q RECOVERED-LATEST $TEST_DIR/out.txt"

# ============================================================
echo "Case 47: an empty binary_version falls back to version with the legacy semantics (#818)"
# ============================================================
# A present-but-empty binary_version reads the same as an absent one (Case 11):
# the grep finds nothing, the `if [[ -z "$DESIRED_VERSION" ]]` fallback reads
# `version`, and HAS_BINARY_VERSION stays false, so the runtime records the
# shell version. The case also checks that the wrapper asked for that release.
# The comparisons are literal (grep -F): the dots in 9.9.9 are not wildcards.
reset_state
seed_installed "OLD-RUN-EMPTY" "1.0.0"
printf '{"name":"test","version":"9.9.9","binary_version":""}\n' \
    > "$FAKE_PLUGIN/.claude-plugin/plugin.json"
printf '404\n' > "$SCEN/api_pinned.code"
printf '404\n' > "$SCEN/api_latest.code"
run_wrapper
assert "empty binary_version: old binary runs" 'grep -Fq OLD-RUN-EMPTY "$TEST_DIR/out.txt"'
assert "empty binary_version: pin is version (legacy semantics)" 'grep -Fq "\"version_at_spawn\":\"9.9.9\"" "$RUNTIME"'
assert "empty binary_version: the wrapper asked for release v9.9.9" \
    'grep -Fqx "https://api.github.com/repos/PsychQuant/che-apple-mail-mcp/releases/tags/v9.9.9" "$TEST_DIR/curl-urls.log"'

# ============================================================
echo "Case 48: snapshot of the pin read that plugin-update's pin reader reads (#818)"
# ============================================================
# plugin-update reads this plugin's binary pin from the wrapper's source
# (plugin_binary_pin in che-plugin-devtools), and that reader accepts a closed
# set of shell forms: the version fallback in an `else` made it report the pin
# unreadable. This case is a SNAPSHOT of the block, not a compatibility check:
# it fails when the block's text changes, but it cannot see every edit the
# reader rejects (for example a block wrapped around these lines without
# re-indenting them). The reader lives in another repository, so this suite
# does not run it; after changing the block, run plugin_binary_pin on the
# plugin and update this snapshot in the same commit (see #818).
# A plain heredoc into a file, not $(cat <<…): bash 3.2 (the suite runs under
# /bin/bash) joins backslash-newline inside a heredoc in command substitution.
cat > "$TEST_DIR/pin-block.expected" <<'PINEOF'
DESIRED_VERSION=""
HAS_BINARY_VERSION=false
if [[ -f "$PLUGIN_JSON" ]]; then
    DESIRED_VERSION=$(grep -oE '"binary_version":[[:space:]]*"[^"]+"' "$PLUGIN_JSON" 2>/dev/null \
        | head -1 | cut -d'"' -f4 || true)
    if [[ -n "$DESIRED_VERSION" ]]; then
        HAS_BINARY_VERSION=true
    fi
    if [[ -z "$DESIRED_VERSION" ]]; then
        DESIRED_VERSION=$(grep -oE '"version":[[:space:]]*"[^"]+"' "$PLUGIN_JSON" 2>/dev/null \
            | head -1 | cut -d'"' -f4 || true)
    fi
fi
PINEOF
awk '$0 == "DESIRED_VERSION=\"\"" {on=1} on {print} on && $0 == "fi" {exit}' "$REAL_WRAPPER" \
    > "$TEST_DIR/pin-block.actual"
assert "pin-read block matches the snapshot" \
    'cmp -s "$TEST_DIR/pin-block.expected" "$TEST_DIR/pin-block.actual"'
# Count the textual tokens `DESIRED_VERSION=` and `DESIRED_VERSION+=` in the
# wrapper at the boundaries the reader uses (line start, whitespace, ; & | { (
# before the name), comment lines excluded: exactly the three in the snapshot.
# Other ways to assign (an indexed `DESIRED_VERSION[0]=`, `read`, `printf -v`)
# are not counted.
grep -vE '^[[:space:]]*#' "$REAL_WRAPPER" \
    | grep -oE '(^|[[:space:];&|{(])(export[[:space:]]+|local[[:space:]]+)?DESIRED_VERSION\+?=' \
    > "$TEST_DIR/pin-assignments.txt"
assert "DESIRED_VERSION= and DESIRED_VERSION+= tokens: only the snapshot's 3" \
    '[ "$(wc -l < "$TEST_DIR/pin-assignments.txt" | tr -d " ")" = 3 ]'

# ============================================================
echo "Case 49: no plugin.json — the pin stays empty (#818)"
# ============================================================
# With the manifest missing, `if [[ -f "$PLUGIN_JSON" ]]` skips both reads and
# DESIRED_VERSION keeps its leading "" (#818). Under `set -u` the wrapper must
# still run the installed binary, and with no pin it looks nothing up. Two
# checks: the latest release offers a newer binary with a matching digest, so a
# lookup that installs would run it; and the curl shim's call log, which holds a
# probe line written through the shim before the run, must hold exactly that
# line afterwards, so any call the wrapper makes, even one whose answer it
# ignores, fails the case. A call the shim cannot record stops the suite.
reset_state
seed_installed "OLD-RUN-NOMANIFEST" "1.0.0"
rm -f "$FAKE_PLUGIN/.claude-plugin/plugin.json"
write_api api_latest "3.0.0" yes
write_mock_binary_content "NEW-RUN-UNEXPECTED"
write_matching_sha
WRAPPER_TEST_SCEN="$SCEN" WRAPPER_TEST_URL_LOG="$TEST_DIR/curl-urls.log" WRAPPER_TEST_SUITE_PID="$$" \
    "$SHIM/curl" -s "https://probe.invalid/url-log-check" > /dev/null 2>&1
printf '%s\n' "https://probe.invalid/url-log-check" > "$TEST_DIR/curl-urls.expected"
run_wrapper
assert "no plugin.json: the wrapper called curl not at all (the log holds only the probe)" \
    'cmp -s "$TEST_DIR/curl-urls.expected" "$TEST_DIR/curl-urls.log"'
assert "no plugin.json: old binary runs" 'grep -Fq OLD-RUN-NOMANIFEST "$TEST_DIR/out.txt"'
assert "no plugin.json: no release was looked up (the newer binary did not run)" \
    'grep -Fq NEW-RUN-UNEXPECTED "$TEST_DIR/out.txt"; [ $? -eq 1 ]'
assert "no plugin.json: no unbound-variable error" 'grep -Fq "unbound variable" "$TEST_DIR/err.txt"; [ $? -eq 1 ]'
assert "no plugin.json: runtime pin is unknown" 'grep -Fq "\"version_at_spawn\":\"unknown\"" "$RUNTIME"'

# ============================================================
echo "Case 50: a manifest path that is not a regular file is skipped (#818)"
# ============================================================
# `if [[ -f "$PLUGIN_JSON" ]]` skips a manifest path that is not a regular file;
# without it, grep reads whatever the path yields, and on a FIFO with no writer
# it blocks and the installed binary never starts (#818 verify round 2). Here
# plugin.json is a symbolic link to /dev/stdin and the wrapper's stdin is a
# pipe carrying a manifest that pins 7.7.7: never a regular file, and never
# blocking. With the guard, the wrapper ignores it and records `unknown`;
# without it, grep reads 7.7.7 and the runtime records something else.
reset_state
seed_installed "OLD-RUN-NONREGULAR" "1.0.0"
NONREG_MANIFEST="$FAKE_PLUGIN/.claude-plugin/plugin.json"
printf '404\n' > "$SCEN/api_pinned.code"
printf '404\n' > "$SCEN/api_latest.code"
NONREG_OK=no
rm -f "$NONREG_MANIFEST" && ln -s /dev/stdin "$NONREG_MANIFEST" \
    && [ -L "$NONREG_MANIFEST" ] && [ "$(readlink "$NONREG_MANIFEST")" = /dev/stdin ] && NONREG_OK=yes
assert "non-regular plugin.json: the fixture is a symlink to /dev/stdin" '[ "$NONREG_OK" = yes ]'
# Only a verified symlink to /dev/stdin is opened below: anything else left at
# that path (a FIFO, say) could block.
if [ "$NONREG_OK" = yes ]; then
    assert "non-regular plugin.json: through a pipe it is not a regular file but is readable" \
        'printf "%s" probe | { [ ! -f "$NONREG_MANIFEST" ] && [ "$(cat "$NONREG_MANIFEST")" = probe ]; }'
    printf '{"name":"test","version":"9.9.9","binary_version":"7.7.7"}\n' | run_wrapper
    assert "non-regular plugin.json: old binary runs" 'grep -Fq OLD-RUN-NONREGULAR "$TEST_DIR/out.txt"'
    assert "non-regular plugin.json: runtime pin is unknown (the manifest was skipped)" \
        'grep -Fq "\"version_at_spawn\":\"unknown\"" "$RUNTIME"'
fi
rm -f "$NONREG_MANIFEST"

# ============================================================
# spec-example: shared-binary-install / which binary runs
echo "Case 49 (#845): a session with an older pin keeps the newer binary"
# ============================================================
write_plugin_json_rollback() {
    printf '{"name":"test","version":"9.9.9","binary_version":"%s","binary_rollback_from":"%s"}\n' "$1" "$2" \
        > "$FAKE_PLUGIN/.claude-plugin/plugin.json"
}
reset_state
write_plugin_json "2.99.0"; seed_installed "NEWER" "2.100.0"
write_api api_pinned "2.99.0" yes; write_mock_binary_content "OLDER"; write_matching_sha
run_wrapper
assert "the newer binary runs" "grep -q NEWER $TEST_DIR/out.txt"
assert "nothing was asked or downloaded" "[ ! -s $TEST_DIR/curl-urls.log ]"
assert "stderr names both versions" "grep -q 'installed v2.100.0 is newer than the v2.99.0 of this session' $TEST_DIR/err.txt"
assert "the sidecar still says 2.100.0" "[ \"\$(cat $SIDECAR)\" = 2.100.0 ]"
assert "the runtime record says what runs, not the pin" "grep -q '\"version_at_spawn\":\"2.100.0\"' $RUNTIME"
assert "no degraded pin is claimed" "grep -q '\"degraded_pin\":\"\"' $RUNTIME"

echo "Case 50 (#845): an older binary is still replaced, and so is one that cannot be compared"
for installed in 2.9.0 2.98.9 NONE garbage 3.0; do
    reset_state
    write_plugin_json "2.99.0"; seed_installed "OLD-IMAGE" "$installed"
    write_api api_pinned "2.99.0" yes; write_mock_binary_content "PINNED"; write_matching_sha
    run_wrapper
    assert "installed $installed: the pinned binary is installed" "grep -q PINNED $TEST_DIR/out.txt"
done

# spec-example: shared-binary-install / a withdrawn release
echo "Case 51 (#845): a release can be withdrawn on purpose"
reset_state
write_plugin_json_rollback "2.99.0" "2.100.0"; seed_installed "WITHDRAWN" "2.100.0"
write_api api_pinned "2.99.0" yes; write_mock_binary_content "ROLLED-BACK"; write_matching_sha
run_wrapper
assert "the withdrawn version is replaced by the pin" "grep -q ROLLED-BACK $TEST_DIR/out.txt"
reset_state
write_plugin_json_rollback "2.99.0" "2.100.0"; seed_installed "FIXED-LATER" "2.100.1"
run_wrapper
assert "a later version than the withdrawn one is kept" "grep -q FIXED-LATER $TEST_DIR/out.txt"

# spec-example: shared-binary-install / a newer server at session start
echo "Case 52 (#845): the hook leaves a newer server running, and stops a withdrawn one"
hook_with() { # <running version>
    ( exec -a CheAppleMailMCP-mock sleep 1000 ) >/dev/null 2>&1 &
    MOCK_PID=$!
    echo "$MOCK_PID" >> "$TEST_DIR/mock_pids"
    sleep 0.2
    printf '{"pid":%d,"started_at":1,"version_at_spawn":"%s","degraded_pin":""}\n' "$MOCK_PID" "$1" > "$RUNTIME"
    : > "$TEST_DIR/err.txt"
    HOME="$TEST_HOME" "$FAKE_PLUGIN/hooks/session-start.sh" 2> "$TEST_DIR/err.txt"
    sleep 0.3
}
reset_state; mkdir -p "$TEST_HOME/bin"
write_plugin_json "2.99.0"; hook_with 2.100.0
assert "a newer server is not stopped" "ps -p $MOCK_PID -o pid= >/dev/null 2>&1"
assert "…and nothing is said about it" "! grep -q 'Killing stale' $TEST_DIR/err.txt"
hook_with 2.98.0
assert "an older server is stopped" "! ps -p $MOCK_PID -o pid= >/dev/null 2>&1"
write_plugin_json_rollback "2.99.0" "2.100.0"; hook_with 2.100.0
assert "a withdrawn server is stopped, so that the pin is installed" "! ps -p $MOCK_PID -o pid= >/dev/null 2>&1"

# spec-example: shared-binary-install / a newer version arrives during the download
echo "Case 53 (#845): a newer version installed during the download is not written over"
reset_state
seed_installed "OLD-298" "2.98.0"; write_plugin_json "2.99.0"
write_api api_pinned "2.99.0" yes; write_mock_binary_content "PINNED-299"; write_matching_sha
: > "$SCEN/pause-download"
HOME="$TEST_HOME" PATH="$RUN_PATH" WRAPPER_TEST_SCEN="$SCEN" \
    bash "$FAKE_PLUGIN/bin/che-apple-mail-mcp-wrapper.sh" > "$TEST_DIR/out.txt" 2> "$TEST_DIR/err.txt" &
WRAPPER_PID=$!
for _ in $(seq 1 1500); do [ -f "$SCEN/download-ready" ] && break; sleep 0.02; done
seed_installed "NEWER-2100" "2.100.0"
: > "$SCEN/release-download"; wait "$WRAPPER_PID"
assert "the newer binary runs" "grep -q NEWER-2100 $TEST_DIR/out.txt"
assert "its version stays recorded" "[ \"\$(cat $SIDECAR)\" = 2.100.0 ]"
assert "stderr says why the download was dropped" "grep -q 'v2.100.0 was installed meanwhile' $TEST_DIR/err.txt"
assert "no marker, and no temporary file" "[ ! -f $MARKER ] && ! find $TEST_HOME/bin -name '*.tmp.*' | grep -q ."

# spec-example: shared-binary-install / the two records disagree
echo "Case 54 (#845): the sidecar and the last server disagree about the version"
records() { # <sidecar> <last server> <which file is later: binary|record>
    reset_state; write_plugin_json "2.99.0"; seed_installed "IMAGE" "$1"
    printf '{"pid":1,"started_at":1,"version_at_spawn":"%s","version_source":"binary","degraded_pin":""}\n' "$2" > "$RUNTIME"
    if [ "$3" = binary ]; then touch -t 202601010000 "$RUNTIME"; else touch -t 202601010000 "$TEST_HOME/bin/CheAppleMailMCP"; fi
    write_api api_pinned "2.99.0" yes; write_mock_binary_content "PINNED-299"; write_matching_sha
    run_wrapper
}
records 2.100.0 2.100.5 record;  assert "both are newer than the pin: kept" "grep -q IMAGE $TEST_DIR/out.txt"
records 2.99.0 2.100.0 record;   assert "a build copied in by hand reported itself newer: kept" "grep -q IMAGE $TEST_DIR/out.txt"
assert "…and nothing was asked or downloaded" "[ ! -s $TEST_DIR/curl-urls.log ]"
records 2.100.0 2.99.0 binary;   assert "the file is later than the last server: the sidecar counts, kept" "grep -q IMAGE $TEST_DIR/out.txt"
records 2.100.0 2.99.0 record;   assert "the last server ran this very file and was not newer: the pin is installed" "grep -q PINNED-299 $TEST_DIR/out.txt"
records 2.98.0 2.97.0 record;    assert "neither is newer: the pin is installed" "grep -q PINNED-299 $TEST_DIR/out.txt"

echo "Case 55 (#845): taking the marker away still asks for the pin again"
reset_state
write_plugin_json "2.99.0"; seed_installed "FALLBACK-2100" "2.100.0"
printf '{"pid":1,"started_at":1,"version_at_spawn":"2.100.0","version_source":"binary","degraded_pin":"2.99.0"}\n' > "$RUNTIME"
write_api api_pinned "2.99.0" yes; write_mock_binary_content "PINNED-299"; write_matching_sha
run_wrapper
assert "the pin replaces its own fallback" "grep -q PINNED-299 $TEST_DIR/out.txt"

echo "Case 56 (#845): what is said, and a fallback that is older than what is installed"
records 2.101.0 2.100.0 binary;  assert "both newer, the file is later: the message names the sidecar" "grep -q 'installed v2.101.0 is newer' $TEST_DIR/err.txt"
reset_state
write_plugin_json "2.99.0"; seed_installed "FALLBACK-2100" "2.100.0"
printf '{"pid":1,"started_at":1,"version_at_spawn":"2.100.0","version_source":"binary","degraded_pin":"2.99.0"}\n' > "$RUNTIME"
printf '503\n' > "$SCEN/api_pinned.code"; run_wrapper
assert "marker gone, GitHub does not answer: the stand-in runs" "grep -q FALLBACK-2100 $TEST_DIR/out.txt"
rm "$SCEN/api_pinned.code"; write_api api_pinned "2.99.0" yes; write_mock_binary_content "PINNED-299"; write_matching_sha; run_wrapper
assert "…and the next start asks for the pin again, as the message says" "grep -q PINNED-299 $TEST_DIR/out.txt"
reset_state
write_plugin_json "2.101.0"; seed_installed "KEPT-2100" "2.100.0"
write_api api_latest "2.99.0" yes; write_mock_binary_content "LATEST-299"; write_matching_sha; run_wrapper
# spec-example: shared-binary-install / the pin is missing and the last release is older
assert "the pin is missing and the last release is older: the installed one is kept" "grep -q KEPT-2100 $TEST_DIR/out.txt"
assert "…and the miss is remembered" "grep -q '^2.101.0 [0-9]* miss' $MARKER"

update_scenario() {   # $1 installed version, or NONE
    reset_state
    [ "$1" = NONE ] || seed_installed "OLD-RUN" "$1"
    write_plugin_json "2.99.0"; write_api api_pinned "2.99.0" yes; write_mock_binary_content "NEW-RUN-299"; write_matching_sha
    : > "$SCEN/pause-download"
}

echo "Case 57 (#913): the client kills the wrapper during the download"
for INSTALLED in 2.98.0 NONE; do
    update_scenario "$INSTALLED"
    set -m; start_wrapper A 20; set +m   # a process group, so that all of it can be killed
    wait_until "[ -f $SCEN/download-ready ]"
    kill -KILL -- "-$WRAPPER_PID"; wait "$WRAPPER_PID" 2>/dev/null
    : > "$SCEN/release-download"
    # spec-example: shared-binary-install / the client gives up during the download
    assert "installed $INSTALLED: the finished download is installed" "wait_until 'grep -q 2.99.0 $SIDECAR 2>/dev/null' && grep -q NEW-RUN-299 $TEST_HOME/bin/CheAppleMailMCP"
    assert "…and no temporary file is left" "wait_until no_temps"
    : > "$TEST_DIR/curl-urls.log"; run_wrapper
    assert "…and the next start runs it without a request" "grep -q NEW-RUN-299 $TEST_DIR/out.txt && [ ! -s $TEST_DIR/curl-urls.log ]"
done

echo "Case 58 (#913): a slow download does not keep the installed server from starting"
update_scenario 2.98.0
start_wrapper A 1; wait_until "[ -s $TEST_DIR/outA.txt ]"
wait_until "[ -s $RUNTIME ]"
assert "…and the record names the version that runs" "grep -q '\"version_at_spawn\":\"2.98.0\"' $RUNTIME"
# what a server of today writes, with a process that the hook can look for
( exec -a CheAppleMailMCP-mock sleep 1000 ) >/dev/null 2>&1 &
MOCK=$!; echo "$MOCK" >> "$TEST_DIR/mock_pids"
printf '{"pid":%s,"started_at":1,"version_at_spawn":"2.98.0","version_source":"binary","degraded_pin":""}\n' "$MOCK" > "$RUNTIME"
sleep 0.2; run_hook_now
assert "the session-start hook leaves the installed one alone while the download goes on" "kill -0 $MOCK"
# spec-example: shared-binary-install / a download that takes long
assert "the installed one runs while the download goes on" "grep -q OLD-RUN $TEST_DIR/outA.txt && [ ! -e $SCEN/release-download ]"
assert "…and says so" "grep -q 'v2.99.0 is still downloading — starting the installed v2.98.0' $TEST_DIR/errA.txt"
: > "$SCEN/release-download"
assert "the download is installed for the next start" "wait_until 'grep -q 2.99.0 $SIDECAR && no_temps && grep -q ^done $TEST_HOME/bin/.CheAppleMailMCP.update-state'"
touch "$RUNTIME"   # the old server reports after the install
write_plugin_json "2.98.0"; : > "$TEST_DIR/curl-urls.log"; run_wrapper
assert "a session with the older pin keeps it" "grep -q NEW-RUN-299 $TEST_DIR/out.txt && [ ! -s $TEST_DIR/curl-urls.log ]"
printf '{"pid":1,"started_at":1,"version_at_spawn":"2.98.0","version_source":"binary","degraded_pin":""}\n' > "$RUNTIME"
write_plugin_json "2.99.0"
: > "$TEST_DIR/curl-urls.log"; run_wrapper
assert "…which runs it without another request, although the last server reported the old version" "grep -q NEW-RUN-299 $TEST_DIR/out.txt && [ ! -s $TEST_DIR/curl-urls.log ]"
update_scenario NONE
start_wrapper A 1; wait_until "[ -f $SCEN/download-ready ]"; sleep 1.5
assert "with nothing installed the wrapper waits for the download" "kill -0 $WRAPPER_PID && [ ! -s $TEST_DIR/outA.txt ]"
: > "$SCEN/release-download"; wait "$WRAPPER_PID"
assert "…and runs it" "grep -q NEW-RUN-299 $TEST_DIR/outA.txt"

echo "Case 59 (#913): sessions that start together download once"
for CODE in 200 503; do
    update_scenario 2.98.0; printf '%s\n' "$CODE" > "$SCEN/binary.code"
    start_wrapper A 20; P1=$WRAPPER_PID; wait_until "[ -f $SCEN/download-ready ]"
    start_wrapper B 20; P2=$WRAPPER_PID; start_wrapper C 20; P3=$WRAPPER_PID
    sleep 1; : > "$SCEN/release-download"; wait "$P1" "$P2" "$P3"
    [ "$CODE" = 200 ] || { run_wrapper; LATER=$(binary_requests); sed -i '' '$d' "$TEST_DIR/curl-urls.log"; }
    [ "$CODE" = 200 ] && WANT=NEW-RUN-299 || WANT=OLD-RUN
    # spec-example: shared-binary-install / three sessions start together
    assert "HTTP $CODE: one request for the binary" "[ \"\$(binary_requests)\" = 1 ]"
    assert "…and all three run $WANT" "grep -q $WANT $TEST_DIR/outA.txt && grep -q $WANT $TEST_DIR/outB.txt && grep -q $WANT $TEST_DIR/outC.txt"
    assert "…and nothing is left" "wait_until no_temps"
done
assert "a later start tries again" "[ $LATER = 2 ] && grep -q 'the last download of it failed' $TEST_DIR/err.txt"
assert "the sessions that waited say why they run the old one" "grep -q 'another session could not install v2.99.0' $TEST_DIR/errB.txt"

echo "Case 60 (#913): what a killed process left behind"
update_scenario 2.98.0; rm "$SCEN/pause-download"
printf 'downloading 2.99.0 1\n' > "$TEST_HOME/bin/.CheAppleMailMCP.update-state"; : > "$TEST_HOME/bin/.CheAppleMailMCP.update-lock"   # nobody holds it
for F in CheAppleMailMCP.tmp.aaaaA1 .CheAppleMailMCP.meta.aaaaA1 CheAppleMailMCP.tmp.bbbbB1 CheAppleMailMCP.tmp.backup CheAppleMailMCP.tmp.BACKUP; do : > "$TEST_HOME/bin/$F"; done
touch -t 202001010000 "$TEST_HOME/bin/CheAppleMailMCP.tmp.aaaaA1" "$TEST_HOME/bin/.CheAppleMailMCP.meta.aaaaA1" "$TEST_HOME/bin/CheAppleMailMCP.tmp.backup" "$TEST_HOME/bin/CheAppleMailMCP.tmp.BACKUP"
run_wrapper
assert "the record of a killed update does not stop the next one" "grep -q NEW-RUN-299 $TEST_DIR/out.txt"
assert "temporary files older than a day are removed" "[ ! -e $TEST_HOME/bin/CheAppleMailMCP.tmp.aaaaA1 ] && [ ! -e $TEST_HOME/bin/.CheAppleMailMCP.meta.aaaaA1 ]"
assert "a recent one and other files stay" "[ -e $TEST_HOME/bin/CheAppleMailMCP.tmp.bbbbB1 ] && [ -e $TEST_HOME/bin/CheAppleMailMCP.tmp.backup ] && [ -e $TEST_HOME/bin/CheAppleMailMCP.tmp.BACKUP ]"

update_scenario 2.98.0
start_wrapper A 20; P1=$WRAPPER_PID; wait_until "[ -f $SCEN/download-ready ]"; rm "$SCEN/pause-download"
kill -KILL "$(pgrep -P "$P1" -f -- '--update-process')"; wait "$P1"
assert "the update process is killed: the wrapper starts the installed one and says so" "grep -q OLD-RUN $TEST_DIR/outA.txt && grep -q 'the update ended early' $TEST_DIR/errA.txt"
start_wrapper B 20; wait_until "[ -s $TEST_DIR/outB.txt ]"
assert "…and the next one gets the lock while the first curl still runs" "grep -q NEW-RUN-299 $TEST_DIR/outB.txt && [ ! -e $SCEN/release-download ]"
: > "$SCEN/release-download"; wait "$WRAPPER_PID" 2>/dev/null; sleep 0.2   # the first curl sees it, too

echo "Case 61 (#913): a session that waits behind the download of another version"
update_scenario 2.98.0
start_wrapper A 20; P1=$WRAPPER_PID; wait_until "[ -f $SCEN/download-ready ]"
write_plugin_json "2.99.1"; write_api api_pinned "2.99.1" yes
start_wrapper B 1; P2=$WRAPPER_PID; wait "$P2"
assert "it runs the installed one when its time is over" "grep -q OLD-RUN $TEST_DIR/outB.txt"
( exec -a CheAppleMailMCP-mock sleep 1000 ) >/dev/null 2>&1 &
MOCK=$!; echo "$MOCK" >> "$TEST_DIR/mock_pids"
printf '{"pid":%s,"started_at":1,"version_at_spawn":"2.98.0","version_source":"binary","degraded_pin":""}\n' "$MOCK" > "$RUNTIME"; sleep 0.2; run_hook_now
assert "…and its hook does not stop that one, although the download is another version's" "kill -0 $MOCK"
: > "$SCEN/release-download"; wait "$P1"
# spec-example: shared-binary-install / two versions are asked for
assert "…and its own version is installed after the other one" "wait_until 'grep -q 2.99.1 $SIDECAR'"

echo "Case 62 (#913): what an older server left in its record is not about the file that an update installed"
reset_state; seed_installed "OLD-RUN" "2.98.0"
write_plugin_json "2.100.0"; write_api api_pinned "2.100.0" yes; write_mock_binary_content "NEW-RUN-2100"; write_matching_sha; run_wrapper
printf '{"pid":1,"started_at":1,"version_at_spawn":"2.98.0","version_source":"binary","degraded_pin":"2.99.0"}\n' > "$RUNTIME"
write_plugin_json "2.99.0"; write_api api_pinned "2.99.0" yes; run_wrapper
assert "a session whose pin that server stood in for does not put its version back" "grep -q NEW-RUN-2100 $TEST_DIR/out.txt && grep -q 'installed v2.100.0 is newer' $TEST_DIR/err.txt"
reset_state; write_plugin_json "2.99.0"; write_api api_latest "2.100.0" yes; write_mock_binary_content "STAND-IN-2100"; write_matching_sha; run_wrapper
rm -f "$MARKER" "$RUNTIME"; write_api api_pinned "2.99.0" yes; write_mock_binary_content "PINNED-299"; write_matching_sha; run_wrapper
assert "a stand-in is replaced by its pin once the marker is gone, without any record of a server" "grep -q PINNED-299 $TEST_DIR/out.txt"
update_scenario 2.98.0; rm "$SCEN/pause-download"; mkdir "$TEST_HOME/bin/.CheAppleMailMCP.update-lock"; run_wrapper
assert "without a usable lock the update goes on" "grep -q NEW-RUN-299 $TEST_DIR/out.txt"
update_scenario 2.98.0; write_plugin_json_legacy "2.99.0"
start_wrapper A 1; wait_until "[ -s $TEST_DIR/outA.txt ]"
assert "a plugin without binary_version does not record its version for the older server" "grep -q OLD-RUN $TEST_DIR/outA.txt && grep -q '\"version_at_spawn\":\"unknown\"' $RUNTIME"
: > "$SCEN/release-download"; wait_until "grep -q 2.99.0 $SIDECAR && no_temps"

# ============================================================
echo ""
echo "============================================="
echo "Results: $PASS pass, $FAIL fail"
echo "============================================="
if [ "$FAIL" -gt 0 ]; then
    printf "%b\n" "$FAIL_DETAIL"
    exit 1
fi
exit 0
