## 1. Requirement: Direct-write attachments

- [x] 1.1 Test for the Example "one ASCII file and one Chinese file"
- [x] 1.2 Test for the Example "file names"
- [x] 1.3 Test for the Example "media types"
- [x] 1.4 Test for the Example "flag and size"
- [x] 1.5 Test for the Example "a failed upload request removes a draft with attachments"
- [x] 1.6 Test for the Example "files that are refused"
- [x] 1.7 Test for the Example "a file that changes before it is read"
- [x] 1.8 Test for the Example "an html body without a place for the references"
- [x] 1.9 Test for the Example "a reply with an attachment"
- [x] 1.10 Test for the Example "Markdown and HTML bodies with an attachment"
- [x] 1.11 Test for the Example "the attachment caveat of create_draft"
- [x] 1.12 Requirement: Direct-write attachments — Check the files before eligibility and read them after the gates, with the extra refused directories
- [x] 1.13 Requirement: Direct-write attachments — Build the observed layout, the names and the media types
- [x] 1.14 Requirement: Direct-write attachments — Write the attachment flag, the references and the result text
- [x] 1.15 Requirement: Direct-write attachments — Measure the time the write holds the lock at the size limit, on a synthetic store

## 2. Requirement: Direct-write draft path and Requirement: Ineligible composing calls fail without side effects

- [x] 2.1 Requirement: Direct-write draft path — condition 2 as a closed list: rewrite the tests that pinned "any attachment is ineligible"
- [x] 2.2 Requirement: Ineligible composing calls fail without side effects — tool descriptions, rules, README, CHANGELOG and the manifest
- [x] 2.3 All tests in both bundles pass
