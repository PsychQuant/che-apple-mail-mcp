## Why

Every Claude Code session runs the wrapper of the plugin version it started with, and all of them share one binary in `~/bin`. The wrapper installed its own pin whenever the versions differed, so an older session replaced a newer binary for everybody (#845).

## What Changes

- The wrapper keeps an installed version that is newer than its pin, and says so on stderr.
- The session-start hook no longer stops a server that is newer than its pin.
- `binary_rollback_from` in the plugin manifest names a withdrawn version, so that a release can still be taken back.

## Capabilities

### New Capabilities

- `shared-binary-install`: which binary runs when sessions with different plugin versions share one installation

### Modified Capabilities

(none)

## Impact

- Affected specs: shared-binary-install
- Affected code:
  - Modified: plugin/bin/che-apple-mail-mcp-wrapper.sh, plugin/hooks/session-start.sh, plugin/tests/test-wrapper-download.sh, plugin/CHANGELOG.md
