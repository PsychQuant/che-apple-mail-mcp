# archive-mail-thread-order Specification

## Purpose

Defines how the `/archive-mail` date recipe orders the messages of a thread (`thread_sort_key`, `thread_order`, `thread_bounds`), which `/archive-mail`, `/archive-mail-rebuild-threads` and `/archive-mail-view` share. The archive stores each message's date as written, so the order is the best one the stored text allows, and the recipe says where it cannot be exact.

## Requirements

### Requirement: A date whose zone cannot be read is placed by its day

`thread_sort_key` SHALL order a thread's messages as follows. A value `parse_archive_date` reads with a known zone SHALL be placed by its UTC day and time; a value it reads without a zone, or as a date only, SHALL be placed by the day (and time) as written, a date-only value at the start of the day. A value `parse_archive_date` refuses but `to_ymd` gives a day for (for example an RFC-style date with a zone name the recipe refuses, such as a bare `CST`) SHALL be placed by its written day and clock, like a zone-less value; an AM/PM marker right after the clock SHALL be applied to an hour from 1 to 12, any other AM/PM marker and any zone or offset text SHALL be ignored, and a value with no clock SHALL be placed at the start of its day. For a value with a clock whose day, year and AM/PM are read as the sender meant them, the position then differs from the true instant by no more than the zone's offset; no such limit holds for a value read otherwise, such as one with the marker after a zone name (`10:00:00 CST PM`) or an asctime value whose only bare number after the clock was meant as an offset. A value neither reads SHALL sort after every placed value; an ISO-prefixed value `parse_archive_date` refuses is one, because `to_ymd` gives no day for it. A value `parse_archive_date` reads but whose UTC conversion overflows (year 1 or 9999 with an offset) SHALL also sort after every placed value. Ties SHALL be broken by file name. File names are unique within an archive directory, so the order does not depend on the input order; records that repeat both a file name and a position keep their input order. `thread_order` SHALL list as unreadable every value `parse_archive_date` cannot read, those placed by their written day and clock included, and every value whose UTC conversion overflows; the list SHALL be in the order `thread_order` returns the messages. `thread_bounds` SHALL use only values that `parse_archive_date` reads and that, when they have a zone, convert to UTC; a value `parse_archive_date` refuses SHALL NOT become `first_message` or `last_message`, even when it has a position. An RFC `-0000` time SHALL sort at the position of the same time written with `Z`.

#### Scenario: Refused zone names no longer sort months late

- **WHEN** `thread_order` receives messages dated `2026-01-01T00:00:00Z`, `Tue, 30 Jun 2026 10:00:00 CST`, `Wed, 1 Jul 2026 09:00:00 KST` and `2026-12-01T00:00:00Z`, in any order
- **THEN** it returns them in the order January, June 30, July 1, December, and lists the June and July files as unreadable

##### Example: thread order with refused zones

| Dates given (any order) | Order returned | Listed as unreadable |
| --- | --- | --- |
| `2026-01-01T00:00:00Z`, `Tue, 30 Jun 2026 10:00:00 CST`, `Wed, 1 Jul 2026 09:00:00 KST`, `2026-12-01T00:00:00Z` | January, June 30, July 1, December | the June and July files |
| `garbage`, `2026-07-01T00:00:00Z` | `2026-07-01T00:00:00Z`, `garbage` | `garbage` |
| `Tue, 30 Jun 2026 10:00:00 -0000`, `2026-06-30T10:00:00Z` | equal keys; ties broken by file name | none |

##### Example: shapes placed by their written day and clock

| Value (refused by `parse_archive_date`) | Day | Clock |
| --- | --- | --- |
| `Tue, 30 Jun 2026 10:00:00 CST` | 2026-06-30 | 10:00:00 |
| `Tue, 30 Jun 2026 10:00:00 PM` | 2026-06-30 | 22:00:00 |
| `Tue, 30 Jun 2026 10:00:00 CST PM` | 2026-06-30 | 10:00:00 (the marker is not right after the clock) |
| `Tue, 30 Jun 2026 22:00:00 AM` | 2026-06-30 | 22:00:00 (the hour is not 1 to 12) |
| `Tue, 30 Jun 2026 0:30 PM` | 2026-06-30 | 00:30:00 (the hour is not 1 to 12) |
| `Tue, 30 Jun 2026 10:00:00 +0800 (CS` | 2026-06-30 | 10:00:00 |
| `Tue, 30 Jun 2026 10:00:00+0800` | 2026-06-30 | 10:00:00 |
| `Tue, 30 Jun 2026 10:00:00 +9900` | 2026-06-30 | 10:00:00 |
| `June 30, 2026` | 2026-06-30 | 00:00:00 |
| `Tue, 30 Jun 26 10:00:00 KST` | 2026-06-30 | 10:00:00 |
| `Tue, 30 Jun 126 10:00:00 KST` | 2026-06-30 | 10:00:00 |
| `Tue Jun 30 10:00:00 CST 2026` | 2026-06-30 | 10:00:00 |
| `Tue Jun 30 10:00:00 CST 0800` | 0800-06-30 (the only bare number after the clock is the year, as in `to_ymd`) | 10:00:00 |

##### Example: values that sort last

| Value | Why |
| --- | --- |
| `garbage` | no day can be read |
| `2026-06-30T10:00:00 CST` | ISO-prefixed and refused |
| `0001-01-01T00:00:00+08:00` | the UTC conversion overflows |

##### Example: bounds ignore day-placed values

| Messages | `first_message` | `last_message` |
| --- | --- | --- |
| `Tue, 30 Jun 2026 10:00:00 CST`, `2026-07-01T00:00:00Z` | `2026-07-01T00:00:00Z` | `2026-07-01T00:00:00Z` |
| only `Tue, 30 Jun 2026 10:00:00 CST` | null | null |

#### Scenario: A refused-zone reply stays after its parent

- **WHEN** `thread_order` receives a parent dated `2026-06-30T15:00:00Z` and a reply dated `Tue, 30 Jun 2026 20:00:00 CST`, in any order
- **THEN** it returns the parent first, because the reply is placed at 20:00 on June 30 and not at the start of that day, and lists the reply's file as unreadable

#### Scenario: The unreadable list follows the order

- **WHEN** `thread_order` receives `Wed, 1 Jul 2026 09:00:00 KST` (`a.md`), `garbage` (`b.md`), `2026-06-30T12:00:00Z` (`c.md`) and `Tue, 30 Jun 2026 10:00:00 CST` (`d.md`), in any order
- **THEN** it returns `d.md`, `c.md`, `a.md`, `b.md`, and the unreadable list is `d.md`, `a.md`, `b.md`

##### Example: the unreadable list follows the order

| Order returned | Listed as unreadable |
| --- | --- |
| `d.md`, `c.md`, `a.md`, `b.md` | `d.md`, `a.md`, `b.md` |
