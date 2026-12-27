## ADDED Requirements

### Requirement: Damaged attachment names in the local cache

Mail can store an attachment name it failed to decode with `?` or U+FFFD in place of characters and with extra white space, and not the same way in the file name on disk, in the `attachments` row and in the part headers of the `.partial.emlx`. When a named part has no inline body, and neither its exact name nor the part id of an Envelope Index row with that name leads to a cached file, the system SHALL look for the file by the part's MIME number. The number is counted as in RFC 3501 section 6.4.5: the children of the top-level multipart are `1`, `2` and so on, and those of a nested multipart add `.1`, `.2` and so on to its number.

The file SHALL be used only when all of the following hold:

1. The part numbers are certain: every occurrence of a boundary is a whole delimiter line, every multipart is closed, and every child has a header block and is within the nesting limit of the parser.
2. Exactly one part has the requested name. The `attachments` rows of the message could be read from the Envelope Index, and every row with that name that has a part id gives the same number. A read that failed SHALL NOT count as the absence of such a row.
3. `Attachments/<rowId>/` and `Attachments/<rowId>/<number>/` are directories and not symlinks, and the latter holds exactly one entry that is not hidden, a regular file that is not empty and not a symlink.
4. The file name is a damaged rendition of a name of this part, no name of another part is equal to it (white space aside) or fits it, and no other directory of the message holds a file whose name is equal to (white space aside) or fits a name of this part. A damaged rendition is equal to the name after white space is removed, except that a run of damage marks on either side stands for one or more non-ASCII characters; at least one of the two names SHALL contain a mark.
5. The message has at most 500 named parts, 500 cached directories and 500 cached files, and each name to compare has at most 1,024 characters without white space. The sender chooses these numbers, so comparing two names SHALL take a number of steps that grows with their length and not with its square.

When a condition does not hold, the answer SHALL be the one given without this lookup. `list_attachments`, `list_attachments_batch`, `save_attachment` and the attachment export SHALL choose the cached file in the same way and from the same Envelope Index rows: by the exact name, then by the part id of the first row with that name (nothing when that row has no part id, whatever later rows say), then by this lookup. An attachment listed as savable for this reason can therefore be saved under the listed name.

#### Scenario: A damaged file name is found by the part number

- **WHEN** the second part of a `multipart/mixed` message is named `活動報名表.pdf`, has no inline body, and `Attachments/<rowId>/2/` holds only `???名表.pdf`
- **THEN** the attachment is reported as savable and its bytes are those of that file

#### Scenario: A directory that holds a file of another part is not used

- **WHEN** the directory with the number of the requested part holds a file whose name does not fit that part's name, or fits the name of another part too
- **THEN** no bytes are returned and the attachment is reported as it was without the lookup

#### Scenario: The index speaks against the number or cannot be read

- **WHEN** `Attachments/<rowId>/2/` holds a fitting file for the second part, and the index row with its name has the part id `3`, or the `attachments` rows cannot be read
- **THEN** the file is not used by the list, the batch list, `save_attachment` or the export

#### Scenario: Uncertain part numbers are not used

- **WHEN** the message has a child without a header block, or a multipart without its closing boundary
- **THEN** no file is chosen by a part number
