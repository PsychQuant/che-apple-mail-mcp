# archive-mail-attachments Specification

## Purpose

Defines how `/archive-mail` downloads attachment files from archived emails, where they are placed on disk (with data-vs-document routing), and how they are linked from the generated Markdown. Includes the built-in routing defaults, routing precedence, filename preservation, inline images, cross-reference behavior for replies, and how the run reports and audits what it saved.

## Requirements

### Requirement: Skill downloads attachments from archived emails

For every email the run newly archives, on the batch export path as well as the per-email path, the archive-mail workflow SHALL list the email's attachments with `list_attachments` or `list_attachments_batch`, classify each one as data or document, and save it with `save_attachment`. The batch export SHALL be called without `opts.include_attachments`, because its own routing looks at extensions only; its emails SHALL go through the same attachment step as the others. `attachment_name` SHALL be the attachment's original name, and `save_path` SHALL be built from the safe filename (Requirement: Filename preservation on disk with URL encoding in Markdown links only).

An attachment that cannot be saved SHALL NOT stop the run. An error that begins, after a leading `Error: `, with `save_attachment: destination_rejected:` or `save_attachment: destination_write_failed:` SHALL be recorded for the run report; the text SHALL be compared at its start and not searched for, because other errors can carry a name the sender chose. For any other error the workflow SHALL log a warning and go on to the next attachment.

#### Scenario: Attachments of a batch-exported email are downloaded

- **WHEN** an email exported by the batch call has the attachments `report.pdf` and `raw_indicators.csv`
- **THEN** the attachment step lists them, classifies each one, and saves both with `save_attachment`

#### Scenario: One failed attachment does not stop the run

- **WHEN** saving the first of two attachments fails
- **THEN** the workflow still saves the second one and goes on to the next email

#### Scenario: An email without attachments still has its inline images looked at

- **WHEN** `list_attachments` returns an empty list for an email
- **THEN** no attachment is saved for it, and the inline image step still runs for that email

---
### Requirement: Attachment directory matches email Markdown stem

A document attachment SHALL be saved to `{documents_dir}/{email_md_stem}/{safe_filename}`, where `email_md_stem` is the file name of the email's Markdown file without `.md`. A data attachment SHALL be saved to `{data_dir}/{safe_filename}`, with no folder per email. For an email written by the batch export, the stem SHALL be taken from the `written_path` of its manifest item, and SHALL NOT be computed again from the preview or taken from an `opts.filenames` override, because the tool may add a `-N` suffix to the requested name.

#### Scenario: Document and data attachments of one email

- **WHEN** the email archived as `2026-04-08_Re--Analysis-plan.md` has the attachments `report.pdf` and `raw_indicators.csv`, and the configuration has no `attachment_routing`
- **THEN** they are saved to `correspondence/attachments/2026-04-08_Re--Analysis-plan/report.pdf` and `data/raw/raw_indicators.csv`

#### Scenario: The batch export renamed the file

- **WHEN** the requested name was `2026-04-08_Update` and the manifest item's `written_path` ends in `2026-04-08_Update-2.md`
- **THEN** the email's document attachments are saved under `{documents_dir}/2026-04-08_Update-2/`

---
### Requirement: Attachment routing follows config-keyword-extension precedence

Within one set of routing lists, the workflow SHALL compare an attachment's filename with `data_keywords`, then with `document_keywords`, then its extension with `data_extensions`, then with `document_extensions`, and the first match SHALL decide between data and document. The comparison SHALL ignore letter case, and a keyword SHALL match as a substring of the filename. An attachment that no list matches SHALL be classified as document.

This requirement does not say which set of lists comes first when the configuration writes some of them. Requirement: Attachment routing classifies user-written lists before retained defaults, of change `archive-mail-identity-and-routing-merge`, says so (mail#334); until that change is archived, its text is in the change's delta spec.

#### Scenario: A keyword is compared before an extension

- **WHEN** the configuration has no `attachment_routing` and the attachment is `draft_v2.xlsx`
- **THEN** it is classified as document, because the keyword `draft` matches before the extension `xlsx` is looked at

#### Scenario: Nothing matches

- **WHEN** the configuration has no `attachment_routing` and the attachment is `photo.heic`
- **THEN** it is classified as document

##### Example: classification with the built-in lists

| Attachment | Class | Decided by |
| --- | --- | --- |
| `raw_notes.pdf` | data | data keyword `raw` |
| `Figures_dataset.docx` | data | data keyword `data`, compared before the document keyword `Figures` |
| `draft_v2.xlsx` | document | document keyword `draft` |
| `RESULTS.XLSX` | data | data extension `xlsx` |
| `report.pdf` | document | document extension `pdf` |
| `photo.heic` | document | no match |

---
### Requirement: Default routing rules when config is absent

When the configuration file has no `attachment_routing`, the workflow SHALL use these built-in values:

| Sub-key | Built-in value |
| --- | --- |
| `data_extensions` | `csv`, `tsv`, `sav`, `dta`, `parquet`, `feather`, `xlsx`, `sas7bdat` |
| `document_extensions` | `pdf`, `docx`, `doc`, `txt`, `md`, `rtf`, `odt` |
| `data_keywords` | `data`, `raw`, `indicators`, `codebook`, `dataset` |
| `document_keywords` | `Submission`, `Figures`, `Tables`, `Manuscript`, `draft`, `Revision`, `v1`, `v2`, `v3` |
| `data_dir` | `data/raw` |
| `documents_dir` | `correspondence/attachments` |

An `attachment_routing` that is not a mapping SHALL be warned about and treated as absent. A sub-key whose value has the wrong type, a directory given as an empty string, and a sub-key written twice SHALL each be warned about and ignored, so that sub-key keeps its built-in value.

This requirement does not say what a partial `attachment_routing` does to the sub-keys it leaves out, or what a list written with no value means. Requirement: Partial routing configuration keeps unmentioned defaults and Requirement: Attachment routing configuration override granularity, both of change `archive-mail-identity-and-routing-merge`, say so (mail#334); until that change is archived, their text is in the change's delta spec.

#### Scenario: No attachment_routing in the configuration

- **WHEN** the configuration file has no `attachment_routing` and an attachment `responses.sav` is saved
- **THEN** it is classified as data and saved under `data/raw/`

#### Scenario: attachment_routing is not a mapping

- **WHEN** the configuration file has `attachment_routing: data/raw`
- **THEN** the workflow warns about it and uses all six built-in values

#### Scenario: A sub-key has the wrong type

- **WHEN** the configuration file sets `data_dir` to a list
- **THEN** the workflow warns about `data_dir` and saves data attachments under the built-in `data/raw`

---
### Requirement: Filename preservation on disk with URL encoding in Markdown links only

The name of a saved file SHALL come from the `safe_leaf` recipe in `plugin/commands/archive-mail.md`: visible characters (spaces, `&`, CJK text, emoji) stay as they are, and the recipe normalises the name to Unicode NFC, removes control characters, `/`, `\` and leading dots, trims surrounding whitespace, and cuts the name to 200 bytes of UTF-8. An attachment whose name is empty after that SHALL be named after `attachment-` and the first 12 hexadecimal digits of the SHA-256 of its original name. A name that is still empty, `.` or `..`, or still holds a separator or a control character, SHALL be replaced with `unnamed`. When the target folder already holds that name and the run has no record that the same source wrote it, the workflow SHALL add `-2`, `-3` and so on before the extension and SHALL NOT overwrite the other file; a retry for the same source SHALL use the same path again.

Percent-encoding SHALL be applied only to the URL of a Markdown link, once, by `relative_link_url` from the unencoded path relative to the folder of the email's Markdown file, keeping `/` and the unreserved characters. It SHALL NOT be applied to the name on disk. The text shown for a link SHALL be the safe filename passed through `markdown_label`, which escapes ASCII punctuation, so that a sender cannot plant a link through an attachment's name.

#### Scenario: A name with spaces and an ampersand

- **WHEN** the attachment `Figures & Tables20260408.docx` of the email `correspondence/2026-04-08_Re--Analysis-plan.md` is saved to `correspondence/attachments/2026-04-08_Re--Analysis-plan/`
- **THEN** the file on disk is named `Figures & Tables20260408.docx`
- **AND** its link reads `[Figures \& Tables20260408\.docx](attachments/2026-04-08_Re--Analysis-plan/Figures%20%26%20Tables20260408.docx)`

#### Scenario: A name that tries to leave the folder

- **WHEN** an attachment is named `../../notes.txt`
- **THEN** it is saved as `notes.txt` inside the target folder

#### Scenario: Two sources give the same name

- **WHEN** two emails each have a data attachment `raw.csv`
- **THEN** the second is saved as `raw-2.csv` and the first file is unchanged

---
### Requirement: Attachment block placement in Markdown

After saving an email's attachments, the workflow SHALL insert an attachment block into its Markdown, after the signature and before the thread quote. The thread quote SHALL be taken to start at the first line of the email's own body that matches `差出人:`, `寄件者:`, `From:` or `On .* wrote:`; the frontmatter and the header the archive template writes above the body (the simple template writes a `From:` line there) SHALL NOT be looked at. When no line of the body matches, the block SHALL go at the end of the body.

The block SHALL have up to two sections: `Inline images:` with one `![label](url)` line per image that has a saved file and one note line per image that has none (Requirement: Inline cid images are saved under the email's document folder), then `Attachments:` with one `[label](url) (size KB)` line per file. A section with nothing to list SHALL be left out, and an email with neither SHALL get no block, apart from the case in Requirement: Reply without attachments emits cross-reference.

#### Scenario: A reply with a quoted thread

- **WHEN** a reply with one attachment has a signature followed by a line `On Mon, Ada wrote:`
- **THEN** the `Attachments:` section stands between the signature and that line

#### Scenario: An original email without a quote

- **WHEN** an email with one attachment has no line in its body that matches the quote patterns, and the file's header holds `From: Ada`
- **THEN** the `Attachments:` section is the last thing in the body, and the header is unchanged

#### Scenario: Inline images and attachments together

- **WHEN** an email has one inline image and one attachment
- **THEN** the block lists `Inline images:` first and `Attachments:` second

---
### Requirement: Reply without attachments emits cross-reference

When `list_attachments` returns nothing for an email but its body holds a marker of the form `<filename.ext>`, which Mail leaves where it quotes an attachment, the workflow SHALL insert an `Attachments:` block that says the attachments are on the original email from its sender and links to the Markdown file of that email. When the original's stem cannot be worked out because it is not archived, the text SHALL be `(Attachments referenced in thread quote — original not yet archived)`, with no link. Sender and file names in the block SHALL pass through `markdown_label`, and the link's URL through `relative_link_url`.

#### Scenario: The original email is archived

- **WHEN** a reply has no attachment, its quote holds `<report.pdf>`, and the original is archived as `2026-04-08_Analysis-plan.md`
- **THEN** the reply's block names the original's sender and links to `2026-04-08_Analysis-plan.md`

#### Scenario: The original email is not archived

- **WHEN** a reply has no attachment, its quote holds `<report.pdf>`, and the original is not in the archive
- **THEN** the block says `(Attachments referenced in thread quote — original not yet archived)`

---
### Requirement: Inline cid images are saved under the email's document folder

For every newly archived email the workflow SHALL read the HTML body, fetching it with `get_email` and `format: "html"` when only text was read or the email was exported by the batch call, and SHALL take each distinct `cid:` image in it, because `list_attachments` does not return them. Each image SHALL be saved to `{documents_dir}/{email_md_stem}/inline/{safe_inline_name}`. `attachment_name` SHALL be the image's original `alt` text, and `safe_inline_name` SHALL come from the same recipe as other filenames, with a fallback name made from a hash of the cid and never from the cid itself. A cid seen again in the same thread SHALL reuse the file already saved for it in this run; different cids SHALL NOT share a file, even when their safe names are equal.

An image whose `alt` is missing or empty, and an image that cannot be saved, SHALL be listed in the `Inline images:` section as a note with its cid instead of a link, and SHALL NOT stop the run. The note SHALL tell apart an image that cannot be downloaded by name, one whose destination was refused or could not be written (with the error code), and one that failed in the server's staging area (`stage_failed`). The cid and, when there is one, the image's name in a note SHALL pass through `markdown_label`, because both come from the sender's HTML.

#### Scenario: An inline image is saved

- **WHEN** the HTML of the email `2026-05-07_Re--Model-question.md` holds an image with `src="cid:A1"` and `alt="diagram.png"`
- **THEN** it is saved to `{documents_dir}/2026-05-07_Re--Model-question/inline/diagram.png` and shown with an image link under `Inline images:`

#### Scenario: The image cannot be downloaded by name

- **WHEN** `save_attachment` fails for an inline image with an error that is not about the destination or the staging area
- **THEN** the `Inline images:` section holds a note with the cid and the image's name, both passed through `markdown_label`, and the run goes on

---
### Requirement: Skill output report summarizes attachment routing

The run report SHALL state how many attachments were downloaded, how many of them went to `data_dir` and how many to `documents_dir`, and, only when there are any, how many inline images were saved. When nothing was downloaded it SHALL say `附件: 0 個下載` without the breakdown. When a destination was refused or could not be written, the report SHALL list each refused path under `⚠ 附件目的地被拒` with its error code (`destination_rejected` or `destination_write_failed`), and SHALL leave that part out otherwise. Warnings about `attachment_routing` SHALL be listed with the name of the sub-key and without its value.

#### Scenario: Attachments of both classes and inline images

- **WHEN** a run saves 4 data attachments, 11 document attachments and 2 inline images
- **THEN** the report says 15 attachments were downloaded, 4 to the data directory and 11 to the documents directory, and has a line for the 2 inline images

#### Scenario: No attachments

- **WHEN** none of the newly archived emails has an attachment
- **THEN** the report says `附件: 0 個下載` and shows no breakdown

#### Scenario: A destination is refused

- **WHEN** `save_attachment` answers `destination_rejected` for `report.pdf`
- **THEN** the report lists its path and `destination_rejected` under `⚠ 附件目的地被拒`

---
### Requirement: Coverage audit checks saved attachments on disk

After the report, the workflow SHALL compare, for every newly archived email, the number of attachments `list_attachments` gives with the files on disk, and the number of distinct inline `cid:` images in the HTML body with the files under `{email_md_stem}/inline/`. It SHALL warn when files are missing, naming separately the attachments whose destination was refused in this run, the inline images that have only a note, and the inline images that have neither a file nor a note. An inline image that reuses the file this run saved for the same cid in the same thread SHALL count as saved, although the file stands under another email's folder. It SHALL also read each file's size and warn about every file of 0 bytes, whether or not the numbers match.

#### Scenario: The number matches but a file is empty

- **WHEN** an email has one attachment, and the file on disk has 0 bytes
- **THEN** the audit warns that this file is a 0-byte attachment

#### Scenario: A refused destination is not reported as missing

- **WHEN** an email has two attachments, one saved and one refused with `destination_rejected`
- **THEN** the audit says that one attachment was not saved because its destination was rejected, and does not also warn that one is missing

#### Scenario: A repeated signature image is not reported as missing

- **WHEN** a reply repeats `cid:A1`, which this run already saved for an earlier email of the same thread, and the reply has no `inline/` folder
- **THEN** the audit counts that image as saved and gives no warning for it
