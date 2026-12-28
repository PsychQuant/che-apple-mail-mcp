#!/bin/bash
# Version-aware auto-download wrapper for CheAppleMailMCP.
#
# Design:
# - Reads desired version from plugin.json (plugin's intended binary version)
# - Compares against ~/bin/.CheAppleMailMCP.version sidecar
# - Re-downloads when plugin has been updated but binary is stale
# - Keeps an installed binary that is NEWER than the pin (#845): sessions share
#   the binary, and an older session has an older pin. To withdraw a release,
#   ship a plugin with the lower `binary_version` and
#   `"binary_rollback_from": "<withdrawn version>"`: installed versions up to
#   that one are replaced by the pin, later ones are kept.
# - Atomic file swap (unique mktemp + mv) so partial or concurrent downloads
#   never break things (#392: fixed-name .tmp was a TOCTOU window)
# - Downloads are sha256-verified against the release's own asset list (#392).
#   Verification fails CLOSED: the only unverified install is a release that
#   genuinely publishes no .sha256 asset. Being unable to COMPUTE a digest is a
#   refusal, not a downgrade (#398 round 2).
# - Falls back to releases/latest ONLY on a definitive pinned-tag 404; a
#   transient API failure keeps the installed binary and retries next spawn
# - The download runs in a process of its own (#913). Claude Code ends a server
#   that has not answered after 30 seconds, with SIGKILL, which no trap sees; a
#   download inside the wrapper was then finished by an orphaned curl and never
#   installed. See "the update process" below.
#
# THE degraded_pin INVARIANT (#398 round 2). `degraded_pin` is written to
# runtime state if and only if a `.fallback-tried` marker was written for the
# same pin. It means "this pin is known-bad upstream and re-downloading it is
# pointless until the TTL lapses" — the session-start hook reads it (and
# re-validates the marker itself) to suppress a kill it could never fix.
# Every OTHER degraded outcome — transient API failure, download error, digest
# fetch failure, rename failure — deliberately leaves it EMPTY, because for
# those the hook's kill IS the retry trigger: it makes Claude Code respawn us,
# and the next spawn re-attempts the download. Round 1 stamped degraded_pin on
# the transient path too, which suppressed the only respawn trigger and turned
# "retries next spawn" into "never retries".
#
# State files in ~/bin (all prefixed .CheAppleMailMCP.):
#     .version         — sidecar: ACTUAL installed binary tag (#77)
#     .runtime.json    — pid/started_at/version_at_spawn (+degraded_pin) for the
#                        session-start staleness hook (#76/#393)
#     .fallback-tried  — "<pin> <epoch> <miss|verify|miss-verify>": a pin found definitively
#                        missing (miss) or failing digest verification (verify)
#                        upstream; miss-verify preserves a missing pin plus a
#                        fallback digest failure. Suppresses re-download for RETRY_TTL seconds
#                        or until the pin changes (#392).
#                        Deleting the file forces an immediate retry.
#     .update-lock     — an update process holds flock(2) on it while it works (#913).
#                        The file stays; the kernel drops the lock with the process.
#     .update-state    — "<downloading|done|failed> <pin> <number>" of the last update
#                        process; every change has the next number. Second line:
#                        "<version> <inode:time:size> <pin|->" of the binary that an update
#                        installed last, and the pin when it stands in for another version.

set -u
set +C   # an inherited noclobber would refuse the files made by mktemp

REPO="PsychQuant/che-apple-mail-mcp"
BINARY_NAME="CheAppleMailMCP"
INSTALL_DIR="$HOME/bin"
BINARY="$INSTALL_DIR/$BINARY_NAME"
VERSION_FILE="$INSTALL_DIR/.${BINARY_NAME}.version"
FALLBACK_MARKER="$INSTALL_DIR/.${BINARY_NAME}.fallback-tried"
RUNTIME_FILE="$INSTALL_DIR/.${BINARY_NAME}.runtime.json"
RETRY_TTL=86400        # retry a marked-unavailable pin at most once a day
META_TIMEOUT=30        # API / digest calls: small bodies, fail fast
BINARY_TIMEOUT=1800    # the binary is ~90 MB; nobody waits for a slow download any more (#913)
UPDATE_WAIT=20         # then the installed binary starts; Claude Code gives a server 30 seconds (#913)
UPDATE_LOCK="$INSTALL_DIR/.${BINARY_NAME}.update-lock"
UPDATE_STATE="$INSTALL_DIR/.${BINARY_NAME}.update-state"

file_identity() { /usr/bin/stat -f '%i:%m:%z' "$1" 2>/dev/null || true; }

read_update_state() {
    local state pin number
    LAST_UPDATE=""; LAST_NUMBER=0                               # state and pin; number
    COMMITTED_VERSION=""; COMMITTED_FILE=""; COMMITTED_FOR=""   # what an update process installed last
    [[ -f "$UPDATE_STATE" ]] || return 0
    {
        read -r state pin number _ && [[ "${number:-}" =~ ^[0-9]{1,12}$ ]] && { LAST_UPDATE="$state $pin"; LAST_NUMBER=$((10#$number)); }
        read -r COMMITTED_VERSION COMMITTED_FILE COMMITTED_FOR _
    } 2>/dev/null < "$UPDATE_STATE"
    return 0
}
read_update_state
NUMBER_SEEN=$LAST_NUMBER   # before anything else: an update that ends from now on ends during this start

# Every temp this script makes, removed on any exit path. Unique names (#392)
# closed a TOCTOU window but gave up the old fixed-name file's one virtue: it
# could not accumulate. Without this trap an interrupted spawn leaks a whole
# binary into ~/bin, unbounded (#398 round 2).
TEMPS=()
cleanup_temps() {
    [[ ${#TEMPS[@]} -gt 0 ]] && rm -f "${TEMPS[@]}" 2>/dev/null
    return 0
}
trap cleanup_temps EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
# Result lands in $NEW_TEMP rather than on stdout: `X=$(new_temp ...)` would run
# the function in a SUBSHELL, so the registration would be discarded and the
# trap would have nothing to clean — the leak this exists to prevent, hidden
# behind a function that looks like it is doing the job.
NEW_TEMP=""
new_temp() {
    if ! NEW_TEMP=$(mktemp "$1"); then
        NEW_TEMP=""
        echo "$BINARY_NAME: ERROR — cannot create temporary file for $1" >&2
        return 1
    fi
    TEMPS+=("$NEW_TEMP")
    return 0
}

# Locate plugin root via wrapper's own path (more reliable than $CLAUDE_PLUGIN_ROOT
# which isn't guaranteed in MCP spawn env). Wrapper lives at PLUGIN_ROOT/bin/*.sh.
PLUGIN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN_JSON="$PLUGIN_ROOT/.claude-plugin/plugin.json"

# Read desired BINARY version from plugin.json. Prefer the explicit
# `binary_version` field (introduced for #77 — disambiguates from the
# plugin shell's own `version`). Fall back to `version` for plugins that
# haven't migrated yet — they pay the existing silent-skip risk for
# binary-only releases (documented in #77).
#
# Keep this block in its current form (#818). plugin-update reads the pin from
# this file with plugin_binary_pin (che-plugin-devtools), which accepts a
# closed set of shell forms; this is che-keychain's form, which it reads. Each
# part has a reason:
#   - DESIRED_VERSION="" first: it stays defined under `set -u` when the reads
#     below are skipped. The reader accepts this one leading empty literal.
#   - `if [[ -f "$PLUGIN_JSON" ]]` around the reads: a manifest path that is not
#     a regular file (a FIFO, for example) is skipped instead of blocking grep.
#   - the version fallback inside `if [[ -z "$DESIRED_VERSION" ]]`, not in an
#     `else`: the reader reported the `else` form as unreadable.
# plugin/tests/test-wrapper-download.sh snapshots the block (Case 48); that
# snapshot does not prove the reader still reads it, so run plugin_binary_pin
# after changing anything here.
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

# version_newer A B: A is a higher x.y.z than B. Anything that is not three plain numbers cannot be compared: false.
# The same function stands in hooks/session-start.sh and bin/che-apple-mail-mcp-wrapper.sh; change both (#845).
version_newer() {
    local re='^([0-9]{1,9})\.([0-9]{1,9})\.([0-9]{1,9})$' a1 a2 a3
    [[ "$1" =~ $re ]] || return 1
    a1=$((10#${BASH_REMATCH[1]})); a2=$((10#${BASH_REMATCH[2]})); a3=$((10#${BASH_REMATCH[3]}))
    [[ "$2" =~ $re ]] || return 1
    (( a1 != 10#${BASH_REMATCH[1]} )) && { (( a1 > 10#${BASH_REMATCH[1]} )); return; }
    (( a2 != 10#${BASH_REMATCH[2]} )) && { (( a2 > 10#${BASH_REMATCH[2]} )); return; }
    (( a3 > 10#${BASH_REMATCH[3]} ))
}
# keep_newer INSTALLED PIN ROLLBACK_FROM: the installed version is newer than the pin and was not withdrawn (#845).
# Every session shares one binary, and a session keeps the plugin version it started with. Without this, a session
# with an older pin put its older binary back for all of them.
keep_newer() {
    version_newer "$1" "$2" || return 1
    [[ -z "$3" ]] || version_newer "$1" "$3"
}

# The highest withdrawn version, when this plugin takes a release back (#845).
ROLLBACK_FROM=""
if [[ "$HAS_BINARY_VERSION" == true ]]; then
    ROLLBACK_FROM=$(grep -oE '"binary_rollback_from":[[:space:]]*"[^"]+"' "$PLUGIN_JSON" 2>/dev/null \
        | head -1 | cut -d'"' -f4 || true)
fi

# --- the update process (#913) -------------------------------------------------
#
# When a download is needed, the wrapper starts this file again as
# `<this file> --update-process <number that the wrapper saw in UPDATE_STATE>`. That process is in a
# process group of its own and does the deciding, the download and the install. It
# never touches the runtime record and never starts the server. Its exit status:
# 0 done or nothing to do; 1 failed, and no binary is installed; 20 + 1 (this pin is
# degraded) + 2 (sidecar not written).
#
# One update process works at a time: it holds flock(2) on UPDATE_LOCK, through a
# descriptor of this shell. The others wait for it and then decide again.
# hooks/session-start.sh looks at the same lock.
UPDATER=false
LOCKED=false
INSTALLED_NOW=false
if [[ "${1:-}" == --update-process ]]; then
    UPDATER=true
    [[ "${2:-}" =~ ^[0-9]{1,12}$ ]] && NUMBER_SEEN=$((10#$2))
fi

# For a message that the wrapper has just printed: the updater goes the same way again.
note() { [[ "$UPDATER" == true ]] || echo "$BINARY_NAME: $1" >&2; }

take_update_lock() {
    [[ ! -L "$UPDATE_LOCK" ]] && { [[ -f "$UPDATE_LOCK" ]] || [[ ! -e "$UPDATE_LOCK" ]]; } || return 0
    exec 9>>"$UPDATE_LOCK" || return 0
    [[ -x /usr/bin/perl ]] || return 0
    # Waits, also behind several updates. Without a lock (no perl, a file system without flock) the update goes on:
    # every install is one rename of a verified file, and refusing would mean that this computer never gets an update again.
    local rc
    /usr/bin/perl -e 'alarm shift; open(my $f, ">&=", 9) or exit 1; exit(flock($f, 2) ? 0 : 1)' "$((BINARY_TIMEOUT * 4))"; rc=$?
    if (( rc == 142 )); then   # SIGALRM
        echo "$BINARY_NAME: other updates have been running for two hours — giving up; the next start tries again" >&2
        exit 0
    fi
    if (( rc != 0 )); then exec 9>&-; return 0; fi
    LOCKED=true
}

# $1: downloading, done or failed.
record_update() {
    # Without a lock another update may have written meanwhile; only one that installed something replaces that part.
    [[ "$INSTALLED_NOW" == true ]] || read_update_state
    LAST_NUMBER=$((LAST_NUMBER + 1))
    [[ ! -d "$UPDATE_STATE" ]] && new_temp "$UPDATE_STATE.XXXXXX" \
        && printf '%s %s %s\n%s %s %s\n' "$1" "${DESIRED_VERSION:-none}" "$LAST_NUMBER" "$COMMITTED_VERSION" "$COMMITTED_FILE" "$COMMITTED_FOR" > "$NEW_TEMP" \
        && mv "$NEW_TEMP" "$UPDATE_STATE"
    return 0
}

# Files of processes that were killed, by this version or an earlier one, a day after
# their last change. Six letters or digits, as mktemp makes them, and not a word such
# as "backup" or "BACKUP": a name in one case only is left alone.
remove_old_temps() (
    exec 9>&-   # as in http_get
    local any='[A-Za-z0-9]' low='[a-z]' up='[A-Z]' n
    any="$any$any$any$any$any$any"; low="$low$low$low$low$low$low"; up="$up$up$up$up$up$up"
    for n in "$BINARY_NAME.tmp" ".$BINARY_NAME.meta" ".$BINARY_NAME.sha" ".$BINARY_NAME.version" \
             ".$BINARY_NAME.runtime.json" ".$BINARY_NAME.fallback-tried" ".$BINARY_NAME.update-out" ".$BINARY_NAME.update-state"; do
        LC_ALL=C find "$INSTALL_DIR/" -maxdepth 1 -type f -mmin +1440 -name "$n.$any" ! -name "$n.$low" ! -name "$n.$up" -exec rm -f {} + 2>/dev/null || true
    done
)

if [[ "$UPDATER" == true ]]; then
    trap '' HUP
    take_update_lock
    remove_old_temps
fi

# Start the update process and wait for it: up to UPDATE_WAIT seconds when there is a
# binary to start meanwhile, and to the end when there is none. Sets UPDATE_STATUS;
# it stays empty when the update still runs.
UPDATE_STATUS=""
run_update() {
    local end=$((SECONDS + UPDATE_WAIT)) had_binary=false pid
    [[ -x "$BINARY" ]] && had_binary=true
    mkdir -p "$INSTALL_DIR"
    # The messages go through a file without a name, so that nobody has to remove it. Not a pipe: the update must
    # be able to write when the wrapper is gone.
    if new_temp "$INSTALL_DIR/.${BINARY_NAME}.update-out.XXXXXX"; then exec 7>"$NEW_TEMP" 8<"$NEW_TEMP"; rm -f "$NEW_TEMP"
    else exec 7>/dev/null 8</dev/null; fi
    set -m   # a process group of its own: ending the wrapper's group must not end the update
    "$BASH" "${BASH_SOURCE[0]}" --update-process "$NUMBER_SEEN" < /dev/null >&7 2>&1 7>&- 8<&- &
    pid=$!
    set +m
    exec 7>&-
    while kill -0 "$pid" 2>/dev/null; do
        [[ "$had_binary" == false ]] || (( SECONDS < end )) || break
        sleep 0.1
    done
    if ! kill -0 "$pid" 2>/dev/null; then wait "$pid" && UPDATE_STATUS=0 || UPDATE_STATUS=$?; fi
    cat <&8 >&2
    exec 8<&-
}

# Read currently installed version from sidecar (empty string if file missing/unreadable).
INSTALLED_VERSION=""
[[ -f "$VERSION_FILE" ]] && INSTALLED_VERSION=$(tr -d '[:space:]' < "$VERSION_FILE" 2>/dev/null || true)
SIDECAR_AT_START="$INSTALLED_VERSION"

# A binary and its sidecar are separate atomic replacements. Two installers
# can interleave them, leaving sidecar A beside binary B indefinitely. A prior
# native image report contradicting that sidecar invalidates the skip decision.
# This may conservatively re-download once after a legitimate external update;
# the next successful native launch publishes matching state and converges.
# Provisional legacy records are deliberately not evidence for this decision.
# A binary that is newer than the pin is not given up for this (#845): when the
# two records disagree, the one made after the other file was last replaced is
# about the file that stands there now.
LAST_DEGRADED_PIN=""
if [[ "$HAS_BINARY_VERSION" == true && -f "$RUNTIME_FILE" ]]; then
    LAST_DEGRADED_PIN=$(/usr/bin/plutil -extract degraded_pin raw -expect string -n -o - "$RUNTIME_FILE" 2>/dev/null || true)
fi
# None of this is asked when an update process installed the file that stands there
# (#913): its own record is about this very file, while a server that was started
# during the download reports its older version, and its pin, after the install.
read_update_state   # again: the first look was for the number
COMMITTED=false
if [[ "$HAS_BINARY_VERSION" == true && -n "$COMMITTED_FILE" && "$COMMITTED_FILE" == "$(file_identity "$BINARY")" ]]; then
    COMMITTED=true
    INSTALLED_VERSION="$COMMITTED_VERSION"
    LAST_DEGRADED_PIN="${COMMITTED_FOR#-}"
fi
if [[ "$HAS_BINARY_VERSION" == true && -n "$INSTALLED_VERSION" && -f "$RUNTIME_FILE" ]] \
   && [[ "$COMMITTED" == false ]]; then
    PREVIOUS_SOURCE=$(/usr/bin/plutil -extract version_source raw -expect string -n -o - "$RUNTIME_FILE" 2>/dev/null || true)
    if [[ "$PREVIOUS_SOURCE" == binary ]]; then
        PREVIOUS_VERSION=$(/usr/bin/plutil -extract version_at_spawn raw -expect string -n -o - "$RUNTIME_FILE" 2>/dev/null || true)
        if [[ -n "$PREVIOUS_VERSION" && "$PREVIOUS_VERSION" != "$INSTALLED_VERSION" ]]; then
            STANDS=""
            if [[ "$RUNTIME_FILE" -nt "$BINARY" ]]; then STANDS="$PREVIOUS_VERSION"
            elif [[ "$BINARY" -nt "$RUNTIME_FILE" ]] || keep_newer "$PREVIOUS_VERSION" "$DESIRED_VERSION" "$ROLLBACK_FROM"; then STANDS="$INSTALLED_VERSION"
            fi
            if keep_newer "$STANDS" "$DESIRED_VERSION" "$ROLLBACK_FROM"; then
                INSTALLED_VERSION="$STANDS"
            else
                note "last running image disagrees with version sidecar; revalidating installed binary"
                INSTALLED_VERSION=""
            fi
        fi
    fi
fi

# --- helpers ------------------------------------------------------------------

# GET $1, body to $2, with a $3-second ceiling (default META_TIMEOUT).
# Echoes the HTTP status code ("000" on transport failure).
# Deliberately NOT -f: distinguishing a definitive 404 from rate-limits /
# timeouts / 5xx is the whole point (#392 round 1: conflating them let one
# transient outage pin the user to the wrong binary permanently).
http_get() {
    [[ -n "$2" ]] || { printf '000'; return 0; }
    exec 9>&-   # every caller is a $( ): when the update process is killed, neither this nor curl may keep its lock
    local code
    code=$(curl -sL --proto '=https' --max-redirs 3 --max-time "${3:-$META_TIMEOUT}" \
        -o "$2" -w '%{http_code}' "$1" 2>/dev/null) || code="000"
    printf '%s' "${code:-000}"
}

# Decode one URL path component before checking its meaning. Encoded separators,
# controls and nested percent escapes are ambiguous across HTTP intermediaries.
# Only sanitized hex digits reach printf's escape interpreter (Bash 3.2).
decode_asset_component() {
    local remaining="$1" decoded="" char hex
    while [[ -n "$remaining" ]]; do
        char=${remaining:0:1}
        remaining=${remaining:1}
        if [[ "$char" == '%' ]]; then
            hex=${remaining:0:2}
            [[ "$hex" =~ ^[0-9a-fA-F]{2}$ && "$hex" != 00 ]] || return 1
            remaining=${remaining:2}
            printf -v char '%b' "\\x$hex"
        fi
        case "$char" in /|\\|%|[[:space:][:cntrl:]]) return 1 ;; esac
        decoded+="$char"
    done
    [[ -n "$decoded" && "$decoded" != . && "$decoded" != .. ]] || return 1
    printf '%s' "$decoded"
}

# The download URL for the asset named exactly $1, from the API body $2.
#
# Parse the assets array and match its name, so JSON whitespace, escapes and
# null fields do not change selection. A rejected digest URL is an invalid
# asset, not evidence that the release omitted its digest.
#
# The URL is then validated STRUCTURALLY, not by string prefix. Round 2 used
# `[[ "$u" == "$prefix"* ]]` plus a basename compare, and round 3 proved that
# is not a pin at all — it validates a string while curl fetches a DIFFERENT
# resource, because curl normalises the path before requesting it:
#
#   .../che-apple-mail-mcp/releases/download/../../../../attacker-org/evil-repo/releases/download/v1/CheAppleMailMCP
#     string starts with the prefix  ✓   basename is CheAppleMailMCP  ✓
#     curl actually GETs → https://github.com/attacker-org/evil-repo/releases/download/v1/CheAppleMailMCP
#
# and because the .sha256 is chosen by the same rule it comes from the same
# attacker path, so verification PASSES and the wrapper reports
# "(sha256 verified)" while exec'ing someone else's binary. A `#fragment` is
# likewise dropped before the request, so the basename check can be satisfied
# by text the server never sees.
#
# Hence: exactly two path components after /download/, no query, no fragment,
# and no component that is a dot-segment in any spelling.
# Return 0 with URL, 2 for a genuinely absent named asset, 1 for invalid
# metadata/URL. Filtering an unsafe checksum URL must never mean "no digest".
# plutil is built into supported macOS versions; no jq/Python bootstrap needed.
asset_url() {
    local want="$1" body="$2" count i asset_name u selected="" found=false
    local re="^https://github\.com/${REPO}/releases/download/([^/?#]+)/([^/?#]+)\$"
    count=$(/usr/bin/plutil -extract assets raw -expect array -o - "$body" 2>/dev/null) || return 1
    [[ "$count" =~ ^[0-9]+$ ]] || return 1
    for ((i=0; i<count; i++)); do
        # A sentinel preserves embedded/trailing newlines for validation.
        asset_name=$(/usr/bin/plutil -extract "assets.$i.name" raw -expect string -n -o - "$body" 2>/dev/null && printf '.') || return 1
        asset_name=${asset_name%.}
        [[ "$asset_name" == "$want" ]] || continue
        [[ "$found" == false ]] || return 1
        found=true
        u=$(/usr/bin/plutil -extract "assets.$i.browser_download_url" raw -expect string -n -o - "$body" 2>/dev/null && printf '.') || return 1
        u=${u%.}
        [[ "$u" != *[[:space:][:cntrl:]]* ]] || return 1
        [[ "$u" =~ $re ]] || return 1
        local tag="${BASH_REMATCH[1]}" name="${BASH_REMATCH[2]}"
        tag=$(decode_asset_component "$tag") || return 1
        name=$(decode_asset_component "$name") || return 1
        [[ "$name" == "$want" ]] || return 1
        selected="$u"
    done
    [[ "$found" == true ]] || return 2
    printf '%s\n' "$selected"
    return 0
}

select_release_assets() {
    URL=$(asset_url "$BINARY_NAME" "$1"); BINARY_ASSET_STATUS=$?
    SHA_URL=$(asset_url "$BINARY_NAME.sha256" "$1"); SHA_ASSET_STATUS=$?
}

# Echoes a lowercase 64-hex digest, or nothing if no tool could produce one.
# Round 1 dispatched on `command -v shasum` alone, so a shasum that EXISTS but
# fails (Apple is sunsetting its perl runtime) skipped the openssl fallback
# entirely, and the caller then reported "no sha256 tool available" and
# installed anyway (#398 round 2).
sha256_of() {
    exec 9>&-   # as in http_get
    local out
    if command -v shasum >/dev/null 2>&1; then
        out=$(shasum -a 256 "$1" 2>/dev/null | awk '{print $1}' | tr 'A-F' 'a-f')
        [[ "$out" =~ ^[0-9a-f]{64}$ ]] && { printf '%s' "$out"; return 0; }
    fi
    if command -v openssl >/dev/null 2>&1; then
        out=$(openssl dgst -sha256 -r "$1" 2>/dev/null | awk '{print $1}' | tr 'A-F' 'a-f')
        [[ "$out" =~ ^[0-9a-f]{64}$ ]] && { printf '%s' "$out"; return 0; }
    fi
    return 1
}

# Whether this machine can hash at all — "this release has no digest" and
# "this machine cannot verify" are different trust decisions and must not
# share a code path.
have_hash_tool() { command -v shasum >/dev/null 2>&1 || command -v openssl >/dev/null 2>&1; }

# A 200 response can still carry an error page. sha256 is the real gate; this
# is a shape check for the one path where no digest is published, so an HTML
# body cannot be chmod'd and exec'd (#398 round 2).
looks_like_html() {
    local head
    head=$(head -c 512 "$1" 2>/dev/null | tr -d '\000')
    case "$head" in
        '<'*|*'<!DOCTYPE'*|*'<html'*|*'<HTML'*) return 0 ;;
        *) return 1 ;;
    esac
}

# JSON string escaping — NOT character deletion. Round 1 ran `tr -cd` over the
# version token, which silently DROPPED legal SemVer build metadata (`+build`);
# the hook then compared that mangled value against the raw plugin.json value,
# so the two could never match again (#398 round 2).
json_escape() {
    printf '%s' "$1" | tr -d '\000-\037' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

# Publish the marker before claiming degraded_pin; a failed write cannot
# suppress retries. A directory is not a valid destination for atomic rename.
write_fallback_marker() {
    local reason="$1"
    if [[ ! -d "$FALLBACK_MARKER" ]] \
       && new_temp "${FALLBACK_MARKER}.XXXXXX" \
       && printf '%s %s %s\n' "$DESIRED_VERSION" "$NOW" "$reason" > "$NEW_TEMP" \
       && mv "$NEW_TEMP" "$FALLBACK_MARKER"; then
        DEGRADED_PIN="$DESIRED_VERSION"
    else
        echo "$BINARY_NAME: WARNING — could not record fallback marker; retries will not be suppressed" >&2
    fi
}

# --- decide whether to download ----------------------------------------------

NEED_DOWNLOAD=false
REASON=""
DEGRADED_PIN=""   # see THE degraded_pin INVARIANT above
SIDECAR_WRITE_FAILED=false
STARTED_MEANWHILE=false   # the installed binary starts while its successor is downloaded (#913)

# Read the marker defensively. An epoch that is not all-digits used to reach
# bash arithmetic directly, where `a[$(...)]` is evaluated as a command; a
# corrupt file also aborted the whole wrapper under `set -u` (#398 round 2).
MARKER_PIN=""
MARKER_EPOCH=0
MARKER_REASON=""
if [[ -f "$FALLBACK_MARKER" ]]; then
    read -r MARKER_PIN MARKER_EPOCH MARKER_REASON _ < "$FALLBACK_MARKER" 2>/dev/null || true
    MARKER_PIN=${MARKER_PIN:-}
    MARKER_REASON=${MARKER_REASON:-}
    if [[ "${MARKER_EPOCH:-}" =~ ^[0-9]{1,12}$ ]]; then
        MARKER_EPOCH=$((10#$MARKER_EPOCH))
    else
        MARKER_PIN=""   # invalid/overflowing marker == no marker
        MARKER_EPOCH=0
    fi
fi
NOW=$(date +%s)
# A future-dated epoch (clock skew, hand-edit) would otherwise suppress retries
# for as long as the skew lasts — years, in the pathological case.
if (( MARKER_EPOCH > NOW + 300 )); then
    MARKER_PIN=""
    MARKER_EPOCH=0
fi
# A marker for a pin we are no longer asking for is dead weight: without this
# it survives until its TTL and misleads the next diagnosis (#398 round 2).
if [[ -n "$MARKER_PIN" ]] && [[ -n "$DESIRED_VERSION" ]] && [[ "$MARKER_PIN" != "$DESIRED_VERSION" ]]; then
    rm -f "$FALLBACK_MARKER" 2>/dev/null
    MARKER_PIN=""
    MARKER_EPOCH=0
fi

if [[ ! -x "$BINARY" ]]; then
    NEED_DOWNLOAD=true
    REASON="binary not installed"
elif [[ "$HAS_BINARY_VERSION" == true ]] && [[ "$MARKER_PIN" != "$DESIRED_VERSION" ]] \
    && [[ "$LAST_DEGRADED_PIN" != "$DESIRED_VERSION" ]] && keep_newer "$INSTALLED_VERSION" "$DESIRED_VERSION" "$ROLLBACK_FROM"; then
    # Not with a marker for this very pin, nor when the last server ran as this
    # pin's stand-in: then the newer binary is this pin's own fallback to the
    # latest release, which has its retry rule below (deleting the marker included).
    echo "$BINARY_NAME: installed v${INSTALLED_VERSION} is newer than the v${DESIRED_VERSION} of this session's plugin — keeping it. Restart the session to load the plugin version that belongs to it" >&2
elif [[ -n "$DESIRED_VERSION" ]] && [[ "$INSTALLED_VERSION" != "$DESIRED_VERSION" ]]; then
    if [[ "$MARKER_PIN" == "$DESIRED_VERSION" ]] && (( NOW - MARKER_EPOCH < RETRY_TTL )); then
        # #392: this pin was definitively missing, or failed verification,
        # upstream within the TTL. Run what is installed; retry when the pin
        # changes, the TTL lapses, or the marker file is deleted by hand.
        # The marker's third field was written but never read, so a tampering
        # signal was reported as "unavailable upstream" (#398 round 2).
        case "$MARKER_REASON" in
            miss-verify) WHY="was unavailable upstream; fallback failed sha256 verification" ;;
            verify) WHY="failed sha256 verification" ;;
            *)      WHY="was unavailable upstream" ;;
        esac
        echo "$BINARY_NAME: pinned v${DESIRED_VERSION} ${WHY} — running installed v${INSTALLED_VERSION:-unknown}; retrying after $(( (MARKER_EPOCH + RETRY_TTL - NOW) / 3600 + 1 ))h or when the pin changes (rm $FALLBACK_MARKER to force)" >&2
        DEGRADED_PIN="$DESIRED_VERSION"
    else
        NEED_DOWNLOAD=true
        REASON="plugin wants v${DESIRED_VERSION}, installed is v${INSTALLED_VERSION:-unknown}"
    fi
fi

# Still this pin's stand-in, or the next spawn would keep it as a newer version and
# never ask for the pin again (#845). Without a marker the hook still stops it.
stay_stand_in() { [[ "$LAST_DEGRADED_PIN" != "$DESIRED_VERSION" ]] || DEGRADED_PIN="$DESIRED_VERSION"; }

if [[ "$NEED_DOWNLOAD" == true && "$UPDATER" == false ]]; then
    [[ "$LAST_UPDATE" != "failed ${DESIRED_VERSION:-none}" ]] || REASON="$REASON; the last download of it failed"
    echo "$BINARY_NAME: $REASON — downloading from $REPO..." >&2
    run_update
    case "$UPDATE_STATUS" in
        "")
            [[ ! -f "$VERSION_FILE" ]] || INSTALLED_VERSION=$(tr -d '[:space:]' < "$VERSION_FILE" 2>/dev/null || true)
            echo "$BINARY_NAME: v${DESIRED_VERSION:-latest} is still downloading — starting the installed v${INSTALLED_VERSION:-unknown} now. The download goes on; the next start uses it" >&2
            STARTED_MEANWHILE=true
            stay_stand_in ;;
        0|1) ;;
        2[0-3])
            (( (UPDATE_STATUS - 20) & 1 )) && DEGRADED_PIN="$DESIRED_VERSION"
            (( (UPDATE_STATUS - 20) & 2 )) && SIDECAR_WRITE_FAILED=true ;;
        *)
            echo "$BINARY_NAME: WARNING — the update ended early (status $UPDATE_STATUS); will retry next spawn" >&2
            stay_stand_in ;;
    esac
    [[ -x "$BINARY" ]] || exit 1
elif [[ "$NEED_DOWNLOAD" == true && -x "$BINARY" && "$LAST_UPDATE" == "failed ${DESIRED_VERSION:-none}" ]] && (( LAST_NUMBER > NUMBER_SEEN )); then
    # It failed while this session was starting. A later start tries again.
    echo "$BINARY_NAME: another session could not install v${DESIRED_VERSION:-latest} just now — keeping installed v${INSTALLED_VERSION:-unknown}, will retry next spawn" >&2
    stay_stand_in
elif [[ "$NEED_DOWNLOAD" == true ]]; then
    record_update downloading
    trap '[[ "$INSTALLED_NOW" == true ]] && record_update done || record_update failed; cleanup_temps' EXIT
    new_temp "${INSTALL_DIR}/.${BINARY_NAME}.meta.XXXXXX"
    META="$NEW_TEMP"
    URL=""
    SHA_URL=""
    BINARY_ASSET_STATUS=1
    SHA_ASSET_STATUS=1
    PIN_DEFINITIVE_MISS=false
    PIN_TRANSIENT=false
    CODE=""

    if [[ -n "$DESIRED_VERSION" ]]; then
        CODE=$(http_get "https://api.github.com/repos/$REPO/releases/tags/v$DESIRED_VERSION" "$META")
        if [[ "$CODE" == "200" ]]; then
            select_release_assets "$META"
            # Tag exists but carries no binary asset. Not a 404, but equally
            # definitive: no retry changes a published release's asset list.
            if [[ "$BINARY_ASSET_STATUS" == 2 ]]; then
                PIN_DEFINITIVE_MISS=true
            elif [[ "$BINARY_ASSET_STATUS" != 0 ]]; then
                PIN_TRANSIENT=true
                echo "$BINARY_NAME: ERROR — invalid release asset metadata; refusing to treat it as a missing pin" >&2
            fi
        elif [[ "$CODE" == "404" ]]; then
            PIN_DEFINITIVE_MISS=true
        else
            PIN_TRANSIENT=true
        fi
    fi

    if [[ -n "$URL" ]]; then
        :   # pinned resolution succeeded
    elif [[ "$PIN_TRANSIENT" == true ]] && [[ -x "$BINARY" ]]; then
        # #392 round 1 (reproduced finding): a transient API failure must NOT
        # churn the install to latest or write a marker — keep what we have.
        # No degraded_pin: the hook's kill is what makes the retry happen
        # (see THE degraded_pin INVARIANT).
        echo "$BINARY_NAME: transient failure resolving pinned v${DESIRED_VERSION} (HTTP ${CODE:-000}) — keeping installed v${INSTALLED_VERSION:-unknown}, will retry next spawn" >&2
        NEED_DOWNLOAD=false
        stay_stand_in
    else
        if [[ "$PIN_TRANSIENT" == true ]]; then
            # Fresh install + transient failure: substituting `latest` for the
            # pin is a real deviation, not a detail. Say so (#398 round 2).
            echo "$BINARY_NAME: WARNING — could not resolve pinned v${DESIRED_VERSION} (HTTP ${CODE:-000}) and no binary is installed; falling back to the latest release" >&2
        fi
        CODE2=$(http_get "https://api.github.com/repos/$REPO/releases/latest" "$META")
        if [[ "$CODE2" == "200" ]]; then
            select_release_assets "$META"
        fi
        # The last release can be older than what is installed (#845).
        LATEST=${URL#*/releases/download/}
        LATEST=$(decode_asset_component "${LATEST%%/*}" || true)
        if [[ "$PIN_DEFINITIVE_MISS" == true && "$HAS_BINARY_VERSION" == true && -x "$BINARY" ]] \
           && keep_newer "$INSTALLED_VERSION" "${LATEST#v}" "$ROLLBACK_FROM"; then
            echo "$BINARY_NAME: pinned v${DESIRED_VERSION} is unavailable upstream, and the latest release v${LATEST#v} is older than the installed v${INSTALLED_VERSION} — keeping the installed one" >&2
            write_fallback_marker miss
            NEED_DOWNLOAD=false
        fi
    fi

    if $NEED_DOWNLOAD; then
    if [[ -z "$URL" ]]; then
        if [[ -x "$BINARY" ]]; then
            echo "$BINARY_NAME: WARNING — no download URL found, keeping existing binary" >&2
            # Both lookups are definitively absent: retrying every spawn
            # cannot select another release. A transient latest failure must
            # remain retryable so it can recover on the next launch.
            if [[ "$PIN_DEFINITIVE_MISS" == true ]] \
               && { [[ "${CODE2:-}" == 404 ]] || { [[ "${CODE2:-}" == 200 ]] && [[ "$BINARY_ASSET_STATUS" == 2 ]]; }; }; then
                write_fallback_marker miss
            fi
        else
            echo "$BINARY_NAME: ERROR — no download URL found at $REPO. Install manually: https://github.com/$REPO/releases" >&2
            exit 1
        fi
    else
        # Validate cheap prerequisites before downloading the full executable.
        # An unavailable digest remains retryable; it must not consume binary
        # bandwidth or suppress recovery behind a 24-hour degraded marker.
        DOWNLOAD_READY=true
        EXPECTED_SHA=""
        if [[ "$SHA_ASSET_STATUS" == 1 ]]; then
            DOWNLOAD_READY=false
            echo "$BINARY_NAME: ERROR — checksum asset metadata or URL is invalid; refusing unverified install" >&2
        elif [[ "$SHA_ASSET_STATUS" == 0 ]]; then
            if ! have_hash_tool; then
                DOWNLOAD_READY=false
                echo "$BINARY_NAME: ERROR — this release publishes a .sha256 but no sha256 tool (shasum/openssl) is available to verify it; refusing unverified install" >&2
            else
                new_temp "${INSTALL_DIR}/.${BINARY_NAME}.sha.XXXXXX"
                SHA_TMP="$NEW_TEMP"
                SHA_CODE=$(http_get "$SHA_URL" "$SHA_TMP")
                EXPECTED_SHA=$(head -1 "$SHA_TMP" 2>/dev/null | awk '{print $1}' | tr 'A-F' 'a-f')
                rm -f "$SHA_TMP"
                if [[ "$SHA_CODE" != "200" ]] || [[ ! "$EXPECTED_SHA" =~ ^[0-9a-f]{64}$ ]]; then
                    DOWNLOAD_READY=false
                    echo "$BINARY_NAME: ERROR — could not fetch a usable .sha256 (HTTP ${SHA_CODE}); refusing unverified install" >&2
                fi
            fi
        fi
        if [[ "$DOWNLOAD_READY" == false ]]; then
            if [[ ! -x "$BINARY" ]]; then
                echo "$BINARY_NAME: ERROR — verification prerequisites failed and no existing binary is available" >&2
                exit 1
            else
                echo "$BINARY_NAME: WARNING — keeping existing binary after verification prerequisites failed" >&2
            fi
        else
        # Unique temp per process (#392 round 1: a shared fixed .tmp let a
        # concurrent spawn swap content between verification and mv).
        new_temp "${BINARY}.tmp.XXXXXX"
        TMP="$NEW_TEMP"
        DL_CODE=$(http_get "$URL" "$TMP" "$BINARY_TIMEOUT")
        if [[ "$DL_CODE" == "200" ]] && [[ -s "$TMP" ]]; then
            # ---- sha256 verification (#392) --------------------------------
            INSTALL_OK=true
            VERIFIED=false
            if [[ "$SHA_ASSET_STATUS" == 2 ]]; then
                if looks_like_html "$TMP"; then
                    INSTALL_OK=false
                    echo "$BINARY_NAME: ERROR — the download returned an HTML page, not a binary, and this release publishes no .sha256 to check it against; refusing install" >&2
                else
                    echo "$BINARY_NAME: note — this release publishes no .sha256 asset; installing unverified" >&2
                fi
            else
                ACTUAL_SHA=$(sha256_of "$TMP" || true)
                if [[ -z "$ACTUAL_SHA" ]]; then
                    # A hash tool is present but produced nothing usable. Fail
                    # closed: the digest exists, so "cannot verify" is a
                    # refusal, not a downgrade (#398 round 2).
                    INSTALL_OK=false
                    echo "$BINARY_NAME: ERROR — sha256 tool present but produced no usable digest; refusing unverified install" >&2
                elif [[ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]]; then
                    INSTALL_OK=false
                    echo "$BINARY_NAME: ERROR — sha256 MISMATCH on downloaded binary (expected ${EXPECTED_SHA}, got ${ACTUAL_SHA}); refusing install. If this persists the release asset may have been tampered with — verify at https://github.com/$REPO/releases before forcing a retry." >&2
                    # Persistent-mismatch guard: without a marker every spawn
                    # re-downloads the same rejected bytes (#398 R1).
                    if [[ -x "$BINARY" ]] && [[ -n "$DESIRED_VERSION" ]]; then
                        if [[ "$PIN_DEFINITIVE_MISS" == true ]]; then
                            write_fallback_marker miss-verify
                        else
                            write_fallback_marker verify
                        fi
                    fi
                else
                    VERIFIED=true
                fi
            fi
            if [[ "$INSTALL_OK" == true ]]; then
                # Explicit mode, and checked: mktemp creates 0600, so relying
                # on `chmod +x` alone silently changed the installed file's
                # permissions (#398 round 2). A failed chmod must not install.
                if ! chmod 755 "$TMP" 2>/dev/null; then
                    INSTALL_OK=false
                    echo "$BINARY_NAME: ERROR — could not make the downloaded file executable; refusing install" >&2
                fi
            fi
            # Sidecar records the ACTUAL downloaded binary tag, parsed
            # from the release URL — keeps the sidecar honest (#77).
            # On a parse failure the honest value is "unknown": writing
            # DESIRED here is exactly the #393 lie this file fixes.
            ASSET_TAG=${URL#*/releases/download/}
            ASSET_TAG=${ASSET_TAG%%/*}
            ACTUAL_VERSION=$(decode_asset_component "$ASSET_TAG" || true)
            ACTUAL_VERSION=${ACTUAL_VERSION#v}
            # The download can take minutes, and another session may have put a newer
            # version there meanwhile (#845): a wrapper from before #913 takes no lock.
            # This look leaves only the moment between it and the rename.
            SIDECAR_NOW=""
            [[ -f "$VERSION_FILE" ]] && SIDECAR_NOW=$(tr -d '[:space:]' < "$VERSION_FILE" 2>/dev/null || true)
            if [[ "$INSTALL_OK" == true && "$HAS_BINARY_VERSION" == true && -x "$BINARY" ]] \
               && [[ "$SIDECAR_NOW" != "$SIDECAR_AT_START" ]] && keep_newer "$SIDECAR_NOW" "$ACTUAL_VERSION" "$ROLLBACK_FROM"; then
                INSTALL_OK=false
                echo "$BINARY_NAME: v${SIDECAR_NOW} was installed meanwhile and is newer than the downloaded v${ACTUAL_VERSION} — keeping it" >&2
            fi
            if [[ "$INSTALL_OK" == true ]]; then
                NEW_FILE=$(file_identity "$TMP")   # of the verified file, whatever stands at the path a moment later
                if mv "$TMP" "$BINARY" 2>/dev/null; then
                    INSTALLED_NOW=true
                    COMMITTED_VERSION="${ACTUAL_VERSION:-unknown}"; COMMITTED_FILE="$NEW_FILE"; COMMITTED_FOR="-"
                    [[ -z "$DESIRED_VERSION" || "$ACTUAL_VERSION" == "$DESIRED_VERSION" ]] || COMMITTED_FOR="$DESIRED_VERSION"
                    if new_temp "${VERSION_FILE}.XXXXXX" \
                       && printf '%s\n' "${ACTUAL_VERSION:-unknown}" > "$NEW_TEMP" \
                       && mv "$NEW_TEMP" "$VERSION_FILE"; then
                        :
                    else
                        SIDECAR_WRITE_FAILED=true
                        rm -f "$VERSION_FILE" 2>/dev/null || true
                        echo "$BINARY_NAME: WARNING — installed binary but could not update version sidecar; runtime version is unknown" >&2
                    fi
                    if [[ "$VERIFIED" == true ]]; then
                        echo "$BINARY_NAME: installed v${ACTUAL_VERSION:-unknown} (sha256 verified)" >&2
                    else
                        echo "$BINARY_NAME: installed v${ACTUAL_VERSION:-unknown} (unverified — no published digest)" >&2
                    fi
                    if [[ "$PIN_DEFINITIVE_MISS" == true ]] && [[ -n "$DESIRED_VERSION" ]]; then
                        # Definitive miss + successful fallback: remember it so
                        # the next spawns don't re-download; TTL + pin-change
                        # + manual rm all clear it (#392).
                        write_fallback_marker miss
                    else
                        rm -f "$FALLBACK_MARKER" 2>/dev/null
                    fi
                else
                    rm -f "$TMP"
                    if [[ -x "$BINARY" ]]; then
                        echo "$BINARY_NAME: WARNING — install rename failed, keeping existing binary" >&2
                    else
                        echo "$BINARY_NAME: ERROR — install rename failed" >&2
                        exit 1
                    fi
                fi
            else
                rm -f "$TMP"
                if [[ ! -x "$BINARY" ]]; then
                    echo "$BINARY_NAME: ERROR — verification failed and no existing binary to fall back to. Install manually: https://github.com/$REPO/releases" >&2
                    exit 1
                fi
            fi
        else
            rm -f "$TMP"
            if [[ -x "$BINARY" ]]; then
                echo "$BINARY_NAME: WARNING — download failed (HTTP ${DL_CODE}), keeping existing binary" >&2
            else
                echo "$BINARY_NAME: ERROR — download failed (HTTP ${DL_CODE})" >&2
                exit 1
            fi
        fi
        fi # DOWNLOAD_READY
    fi
    fi
fi

if [[ "$UPDATER" == true ]]; then
    UPDATE_STATUS=0
    [[ -z "$DEGRADED_PIN" ]] || UPDATE_STATUS=$((UPDATE_STATUS + 1))
    [[ "$SIDECAR_WRITE_FAILED" == false ]] || UPDATE_STATUS=$((UPDATE_STATUS + 2))
    (( UPDATE_STATUS == 0 )) || UPDATE_STATUS=$((UPDATE_STATUS + 20))
    exit "$UPDATE_STATUS"
fi

# Write runtime state (per #76 — let session-start hook detect mid-session staleness).
# Atomic write: mktemp + mv; failures silent (|| true) so they never block spawn.
#
# #393: this provisional record uses the installed sidecar, NOT the desired pin.
# Updated binaries finalize it with their own compiled version after exec;
# older binaries retain this compatibility fallback. Writing DESIRED meant a
# failed download that kept an old binary stamped the new version into runtime
# state and the staleness hook went false-negative forever. When the sidecar is
# missing/unreadable the honest value is "unknown", not the pin (#398 round 1).
# Legacy plugins without `binary_version` keep the old DESIRED semantics — for
# them the hook compares against the SHELL version, and an actual binary tag
# would re-open the #73 spurious-kill trap.
if [[ "$HAS_BINARY_VERSION" == true ]]; then
    RUNTIME_VERSION="unknown"
    if [[ "$SIDECAR_WRITE_FAILED" == false ]] && [[ -f "$VERSION_FILE" ]]; then
        SIDECAR_VALUE=$(tr -d '[:space:]' < "$VERSION_FILE" 2>/dev/null || true)
        [[ -n "$SIDECAR_VALUE" ]] && RUNTIME_VERSION="$SIDECAR_VALUE"
    fi
else
    RUNTIME_VERSION="${DESIRED_VERSION:-unknown}"
    [[ "$STARTED_MEANWHILE" == false ]] || RUNTIME_VERSION="unknown"   # not the version of this plugin yet
fi
{
    new_temp "${RUNTIME_FILE}.XXXXXX" \
        && RT_TMP="$NEW_TEMP" \
        && printf '{"pid":%d,"started_at":%d,"version_at_spawn":"%s","degraded_pin":"%s"}\n' \
            "$$" "$NOW" "$(json_escape "${RUNTIME_VERSION:-unknown}")" "$(json_escape "$DEGRADED_PIN")" \
            > "$RT_TMP" \
        && mv "$RT_TMP" "$RUNTIME_FILE"
} 2>/dev/null || true

cleanup_temps
# Updated servers replace the provisional sidecar-derived record after exec
# with their own PID/version. Older binaries ignore these variables and keep
# the legacy fallback record. Do not opt in legacy shell-version plugins (#73).
if [[ "$HAS_BINARY_VERSION" == true ]]; then
    export CHE_APPLE_MAIL_WRAPPER_PID="$$"
    export CHE_APPLE_MAIL_WRAPPER_STARTED_AT="$NOW"
    export CHE_APPLE_MAIL_DEGRADED_PIN="$DEGRADED_PIN"
else
    unset CHE_APPLE_MAIL_WRAPPER_PID CHE_APPLE_MAIL_WRAPPER_STARTED_AT CHE_APPLE_MAIL_DEGRADED_PIN
fi
exec "$BINARY" "$@"
