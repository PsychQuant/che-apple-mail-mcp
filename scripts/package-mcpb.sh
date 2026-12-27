#!/bin/bash
#
# Package a .mcpb bundle around an ALREADY-BUILT binary (#323).
#
# This exists because `build-mcpb.sh` and `release.sh` used to be two unrelated
# pipelines. The release pipeline builds universal, Developer ID signs, and
# notarizes — because on macOS 26 an ad-hoc binary cannot even trigger a TCC
# dialog (#211), so it structurally cannot acquire the permissions this server
# needs. `build-mcpb.sh` did `swift build -c release` + `cp` + `zip`: measured
# on this machine, arm64-only and `flags=0x20002(adhoc,linker-signed)` with
# `TeamIdentifier=not set`. Desktop users installing the `.mcpb` therefore got a
# binary that could never be granted Full Disk Access.
#
# There is now ONE packaging implementation, and the caller supplies the binary:
# `release.sh` passes the signed+notarized universal one, `build-mcpb.sh` passes
# a dev build and must say so out loud.
#
# Usage:
#   scripts/package-mcpb.sh <binary-path> [output-path]
#
# Env:
#   MCPB_ALLOW_UNSIGNED=1   permit an ad-hoc / non-universal binary (dev only)
#   RELEASE_TOOL=<path>     the built Tools/ReleaseTool; without it this script builds it

set -euo pipefail

BINARY="${1:?usage: package-mcpb.sh <binary-path> [output-path]}"
cd "$(dirname "$0")/.."

[[ -f "$BINARY" ]] || { echo "error: no binary at $BINARY" >&2; exit 1; }

[[ ! -d "${2:-}" ]] || { echo "error: output must name a package file, not a directory" >&2; exit 1; }

# Build a private bundle tree: packaging must not reuse a stale sidecar or
# include unrelated files left in the repository's generated server directory.
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/che-mail-mcpb.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/server"
cp "$BINARY" "$STAGE/server/CheAppleMailMCP"
chmod 755 "$STAGE/server/CheAppleMailMCP"
PACKAGE_BINARY="$STAGE/server/CheAppleMailMCP"
cp mcpb/manifest.json "$STAGE/manifest.json"

# ---- Distribution gate ------------------------------------------------------
# Fails CLOSED. The whole point of #323 is that an unsigned bundle is not a
# lesser bundle — it is one that cannot work at all on a current macOS, and
# nothing downstream would have told the user why.
ARCHS=$(lipo -archs "$PACKAGE_BINARY" 2>/dev/null || echo "")
SIGN_INFO=$(codesign -dvvv "$PACKAGE_BINARY" 2>&1 || true)
TEAM=$(printf '%s' "$SIGN_INFO" | sed -nE 's/^TeamIdentifier=(.*)$/\1/p')

PROBLEMS=()
[[ "$ARCHS" == *arm64* && "$ARCHS" == *x86_64* ]] || \
  PROBLEMS+=("not universal (archs: ${ARCHS:-unknown}) — Intel users get no slice")
[[ -n "$TEAM" && "$TEAM" != "not set" ]] || \
  PROBLEMS+=("not Developer ID signed (TeamIdentifier: ${TEAM:-none}) — macOS 26 TCC cannot grant it permissions (#211)")

if [[ ${#PROBLEMS[@]} -gt 0 ]]; then
    if [[ "${MCPB_ALLOW_UNSIGNED:-}" == "1" ]]; then
        echo "⚠️  DEV BUNDLE — NOT DISTRIBUTABLE:" >&2
        for p in "${PROBLEMS[@]}"; do echo "      - $p" >&2; done
        echo "      Built anyway because MCPB_ALLOW_UNSIGNED=1. Do not ship this." >&2
    else
        echo "error: refusing to package a bundle that cannot work for its users (#323):" >&2
        for p in "${PROBLEMS[@]}"; do echo "      - $p" >&2; done
        echo "" >&2
        echo "  Ship via:  make release-signed VERSION=vX.Y.Z" >&2
        echo "  Dev only:  MCPB_ALLOW_UNSIGNED=1 $0 $BINARY" >&2
        exit 1
    fi
fi

# Query the image that will actually be packaged, after the distribution gate.
# stdin is closed; a failed, malformed or stuck query must not publish a bundle
# with stale/guessed metadata. The unsigned dev opt-in does not bypass this.
# The tool also writes the version next to the binary (#312).
if [[ -z "${RELEASE_TOOL:-}" ]]; then
    swift build --package-path Tools --product ReleaseTool >&2 || { echo "error: could not build Tools/ReleaseTool" >&2; exit 1; }
    RELEASE_TOOL="$(swift build --package-path Tools --show-bin-path)/ReleaseTool"
fi
VERSION=$("$RELEASE_TOOL" packaged-version "$PACKAGE_BINARY" "$STAGE/manifest.json")
[[ -n "$VERSION" && "$(cat "$STAGE/server/.CheAppleMailMCP.version")" == "$VERSION" ]] || {
    echo "error: $RELEASE_TOOL did not state a version" >&2; exit 1; }

# ---- Package ----------------------------------------------------------------
OUTPUT="${2:-mcpb/che-apple-mail-mcp-${VERSION}.mcpb}"
[[ ! -d "$OUTPUT" ]] || { echo "error: output must name a package file, not a directory" >&2; exit 1; }
cp mcpb/icon.png mcpb/PRIVACY.md "$STAGE/"
( cd "$STAGE" && zip -qr bundle.mcpb manifest.json icon.png PRIVACY.md server/ )
mkdir -p "$(dirname "$OUTPUT")"
mv -f "$STAGE/bundle.mcpb" "$OUTPUT"

shasum -a 256 "$OUTPUT" | awk '{print $1}' > "$OUTPUT.sha256"

echo "→ packaged $OUTPUT"
echo "   binary : ${ARCHS:-unknown}${TEAM:+, TeamIdentifier=$TEAM}"
echo "   version: $VERSION"
echo "   sha256 : $(cat "$OUTPUT.sha256")"
