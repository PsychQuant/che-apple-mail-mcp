## MODIFIED Requirements

### Requirement: Search result format backward compatibility

The system SHALL return search result objects with at minimum the fields: `id`, `subject`, `sender`, `date_received`, `account_name`, `mailbox`. The system SHALL additionally include a `to` field containing the To recipient addresses and, in the same form, a `cc` field containing the Cc recipient addresses; each is an array of address strings in the order the index records, and is empty when the index has no such recipient. No Bcc field SHALL be returned: no Bcc row was found in Mail's `recipients` table when the store was read (2026-12-18, #476). A row from the AppleScript fallback carries neither field, so an absent `to` or `cc` means unknown and not empty. The `id` field SHALL contain the message ROWID which is directly compatible with AppleScript's `id of message`. These result objects SHALL appear as elements of the `results` array within the truncation envelope (see "Search and list result truncation envelope"); the per-object field set is unchanged by the envelope.

#### Scenario: Result fields include both legacy and new fields

- **WHEN** a search returns results
- **THEN** each object in `results` contains `id` (integer as string), `subject` (string), `sender` (email address string), `date_received` (ISO 8601 formatted string), `account_name` (human-readable string), `mailbox` (decoded mailbox name string), and `to` and `cc` (arrays of recipient email address strings)

#### Scenario: A recipient match in Cc can be read from the row

- **WHEN** `search_emails` is called with `field: "recipient"` and matches a message by a Cc address
- **THEN** that address is in the row's `cc` and not in its `to`

##### Example: To and Cc keep their own order
- **GIVEN** a message with the To rows `b@example.invalid`, `a@example.invalid` and the Cc rows `d@example.invalid`, `c@example.invalid`, in that recorded order, and a second message with one To row
- **WHEN** both are found with `projection: "full"`
- **THEN** the first has `to` `["b@example.invalid", "a@example.invalid"]` and `cc` `["d@example.invalid", "c@example.invalid"]`, and the second has an empty `cc`

### Requirement: Search and list result truncation envelope

The system SHALL return `search_emails` and `list_emails` results as a JSON envelope object with the keys `results`, `returned`, `limit`, and `truncated`, rather than a bare array. `results` SHALL be the array of result objects (each object retaining all fields defined by "Search result format backward compatibility"). `returned` SHALL be the integer count of objects in `results`. `limit` SHALL be the effective limit applied to the query. `truncated` SHALL be a boolean indicating whether more rows matched than were returned.

On the SQLite fast path the system SHALL determine `truncated` definitively by fetching up to `limit + 1` rows internally, returning at most `limit`, and setting `truncated` to true when more than `limit` rows matched. On the AppleScript fallback path (when the SQLite index is unavailable) the system MAY determine `truncated` heuristically as `returned == limit`, and this heuristic nature SHALL be documented in the tool description.

The shape of the envelope's `results` MAY vary by the `projection` parameter (see "Search result projection and logical dedup"): the default `projection: "full"` retains the result-object shape described above; `projection: "ids"` makes `results` an array of rowId strings within the same `{ results, returned, limit, truncated }` envelope; `projection: "count"` replaces the envelope entirely with `{ count }`. This requirement describes the default `full` projection; the `ids` and `count` variants are normatively defined by "Search result projection and logical dedup".

#### Scenario: Envelope wraps the results array

- **WHEN** `search_emails` or `list_emails` returns
- **THEN** the response is a JSON object containing `results` (array), `returned` (integer), `limit` (integer), and `truncated` (boolean), not a bare array
- **AND** each element of `results` retains the fields `id`, `subject`, `sender`, `date_received`, `account_name`, `mailbox` (and `to` and `cc` for search results)

#### Scenario: Truncation detected when more than limit match (SQLite fast path)

- **WHEN** `search_emails` is called with `limit: 10` and 11 or more messages match
- **THEN** exactly 10 objects are returned in `results`
- **AND** `truncated` is `true`

#### Scenario: No truncation when matches fit within limit (SQLite fast path)

- **WHEN** `search_emails` is called with `limit: 10` and exactly 10 or fewer messages match
- **THEN** `truncated` is `false`
