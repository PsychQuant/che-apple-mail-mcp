## Problem

After an update, a slow connection leaves the plugin on its old binary and without a mail server. Claude Code ends a server that has not answered after 30 seconds. The wrapper downloaded about 90 MB before it started anything, so it was ended during the download, nothing was installed, and the next session started again. Each attempt left the whole file in `~/bin` (#913).

## Root Cause

The wrapper is ended with SIGKILL, which no trap can handle: killing it that way during a download leaves exactly what was found, and SIGTERM alone does not. The `curl` that the wrapper had started went on and finished, but the process that verifies, installs and cleans up was gone.

## Proposed Solution

- The download, the check and the install run in an update process of their own, in its own process group.
- The wrapper waits 20 seconds for it when a binary is installed, and then starts the installed one; the next start uses the new one. With nothing installed it waits to the end.
- A kernel lock lets one update process work at a time. The others wait for its result. The session-start hook leaves the older server alone while an update for its pin runs.
- An update process removes our temporary files that are older than a day.

## Non-Goals

- Making the binary smaller.
- Replacing the server of a running session when the download is done.

## Success Criteria

- A wrapper that is killed during the download still leads to an installed, verified binary and no leftover file.
- Three sessions that start together make one request for the binary.

## Impact

- Affected specs: shared-binary-install
- Affected code:
  - Modified: plugin/bin/che-apple-mail-mcp-wrapper.sh, plugin/hooks/session-start.sh, plugin/tests/test-wrapper-download.sh, plugin/CHANGELOG.md
