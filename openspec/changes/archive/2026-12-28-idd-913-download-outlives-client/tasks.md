## 1. Update process

- [x] 1.1 Cover "A download does not depend on the client that started it" with cases 57 to 62 of plugin/tests/test-wrapper-download.sh and the new end of case 36; verified by running that file, which fails before task 1.2
- [x] 1.2 Move the download into an update process with a lock in plugin/bin/che-apple-mail-mcp-wrapper.sh, and let plugin/hooks/session-start.sh leave a server alone meanwhile; verified by test-wrapper-download.sh and test-session-start-hook.sh
- [x] 1.3 Note the change in plugin/CHANGELOG.md; verified by reading the entry against the cases
