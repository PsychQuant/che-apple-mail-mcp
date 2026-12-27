## 1. 工具

- [x] 1.1 （One definition of a released changelog header）`Tools/Sources/ReleaseTools/Changelog.swift`；`VersionTests` 與 `ManifestVersionTests` 改用它
- [x] 1.2 （The tag is made only when every stated version agrees）`ReleaseVersion`、`JSON`、`VersionChecks`；`release.sh` 改呼叫 `ReleaseTool`
- [x] 1.3 （The bundle takes its version from its binary）`PackagedVersion`；`package-mcpb.sh` 改呼叫 `ReleaseTool`
- [x] 1.4 刪除 Python 版之前，以隨機輸入比對兩版的結果

## 2. Example 的測試

- [x] 2.1 Example「Headers that are not releases」的測試，在 Tools/Tests/ReleaseToolsTests/ChangelogTests.swift
- [x] 2.2 Example「Notes keep fenced headings」的測試，在 Tools/Tests/ReleaseToolsTests/ChangelogTests.swift
- [x] 2.3 Example「release.sh stops before the tag」的測試，在 Tools/Tests/ReleaseToolsTests/ReleaseToolTests.swift
- [x] 2.4 Example「Bytes that a shell would drop」的測試，在 Tools/Tests/ReleaseToolsTests/VersionTests.swift
- [x] 2.5 Example「Every place that states the version」的測試，在 Tools/Tests/ReleaseToolsTests/VersionTests.swift
- [x] 2.6 Example「A refused version preserves the previous package」的測試，在 Tests/CheAppleMailMCPTests/McpbSidecarTests.swift
