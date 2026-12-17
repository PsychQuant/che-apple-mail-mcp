#!/usr/bin/env python3
"""Replay Mail's UPDATE triggers with synthetic rows. Read only schema from Mail.

Run by hand: `python3 Experiments/Path0Flags/verify.py`. The ordinary suite replays the
same UPDATEs on a recorded copy of the definitions (`LocalFlagUpdateReplayTests`, with
`Tests/Fixtures/mail-v10-flag-schema.json`); this script is for another Mail version (#798):
it reads the table and trigger definitions from this Mac's own Envelope Index,
so it needs Full Disk Access and its result depends on the installed Mail
version. It only queries the schema of that store, through a read-only
connection (SQLite may still create or update the `-shm` file beside a store in
WAL mode), and copies no mailbox, address or message data. The synthetic rows
and every UPDATE are in a temporary database. The result that the repository
relies on is recorded in
docs/path0-write-evidence.md.
"""
import json
import sqlite3
import tempfile
from contextlib import closing
from pathlib import Path


TABLES = {"messages", "mailboxes", "labels", "duplicates_unread_count", "local_message_actions",
          "action_messages", "action_flags", "server_messages"}


def read_definitions():
    source = Path.home() / "Library/Mail/V10/MailData/Envelope Index"
    with closing(sqlite3.connect(source.as_uri() + "?mode=ro", uri=True)) as store:
        store.execute("PRAGMA query_only = ON")
        # Only sqlite_schema is queried. No mailbox, address, or message data is copied.
        tables = {name: ddl for name, ddl in store.execute(
            "SELECT name, sql FROM sqlite_schema WHERE type = 'table'") if name in TABLES}
        triggers = [ddl for table, ddl in store.execute(
            "SELECT tbl_name, sql FROM sqlite_schema WHERE type = 'trigger'") if table in TABLES]
    if tables.keys() != TABLES or not triggers:
        raise RuntimeError("Unrecognized Mail schema")
    return list(tables.values()), triggers


def check(ok, reason):
    if not ok:
        raise AssertionError(reason)


def seed(db, definitions):
    tables, triggers = definitions
    db.execute("PRAGMA trusted_schema = OFF")
    db.execute("PRAGMA journal_mode = WAL")
    for sql in tables:
        check(sql.upper().startswith("CREATE TABLE "), "unexpected table definition")
        db.execute(sql)
    # Install triggers after seeding. This isolates UPDATE from Mail's insertion procedure.
    db.execute("""INSERT INTO mailboxes
        (ROWID, url, total_count, unread_count, unseen_count, unread_count_adjusted_for_duplicates)
        VALUES (1, 'imap://TEST/INBOX', 1, 1, 1, 1)""")
    db.execute("""INSERT INTO messages
        (ROWID, global_message_id, subject, mailbox, remote_mailbox, remote_id)
        VALUES (42, 1, 1, 1, 1, 501)""")
    db.execute("""INSERT INTO server_messages
        (message, mailbox, remote_id, read, flagged, deleted, replied, draft, forwarded,
         redirected, junk_level_set_by_user, junk_level, flag_color)
        VALUES (42, 1, 501, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)""")
    for sql in triggers:
        check(sql.upper().startswith("CREATE TRIGGER "), "unexpected trigger definition")
        db.execute(sql)
    db.commit()


def snapshot(db):
    row = db.execute("""SELECT m.read, m.flagged, m.flags, b.unread_count, b.unseen_count,
          (SELECT count(*) FROM local_message_actions),
          (SELECT count(*) FROM action_messages),
          (SELECT count(*) FROM action_flags), s.read, s.flagged
        FROM messages m JOIN mailboxes b ON b.ROWID=m.mailbox
        JOIN server_messages s ON s.message=m.ROWID AND s.mailbox=b.ROWID WHERE m.ROWID=42""").fetchone()
    check(row is not None, "missing fixture")
    return dict(zip(("read", "flagged", "flags", "unread", "unseen", "queued", "actions", "flag_actions",
                     "server_read", "server_flagged"), row))


# spectra-scenario: verified-imap-mutations / A local update lacks an upload action
# spectra-scenario: verified-imap-mutations / A local update lacks an upload action / Read bit and count
def verify():
    definitions = read_definitions()
    results = {}
    with tempfile.TemporaryDirectory(prefix="mail-flag-probe-") as scratch:
        path = Path(scratch) / "synthetic.sqlite"
        with closing(sqlite3.connect(path)) as db:
            seed(db, definitions)
            baseline = snapshot(db)
            for name, edit, expected in [
                ("read_column", "read=1", (1, 0, 0, 1)),
                ("bit_only", "flags=flags|1", (0, 0, 1, 0)),
                ("both", "read=1, flags=flags|1", (1, 0, 1, 0)),
                ("flagged", "flagged=1, flags=flags|16", (0, 1, 16, 1)),
            ]:
                db.execute("BEGIN IMMEDIATE")
                db.execute("UPDATE messages SET " + edit + " WHERE ROWID=42")
                state = snapshot(db)
                results[name] = state
                check(tuple(state[k] for k in ("read", "flagged", "flags", "unread")) == expected,
                      "unexpected local state for " + name)
                check(state["unread"] == state["unseen"], "counter mismatch")
                check(not any(state[k] for k in ("queued", "actions", "flag_actions", "server_read",
                                                  "server_flagged")), "unexpected sync evidence")
                db.rollback()
                check(snapshot(db) == baseline, "rollback left residue")

            db.execute("BEGIN IMMEDIATE")
            db.execute("UPDATE messages SET read=1, flagged=1, flags=flags|17 WHERE ROWID=42")
            with closing(sqlite3.connect(path, timeout=0)) as competing:
                check(snapshot(competing) == baseline, "dirty read from another connection")
                try:
                    competing.execute("BEGIN IMMEDIATE")
                except sqlite3.OperationalError as err:
                    check("locked" in str(err), "unexpected writer failure")
                else:
                    raise AssertionError("competing writer acquired the same lock")
            db.commit()
        with closing(sqlite3.connect(path)) as db:
            state = snapshot(db)
            results["reopened"] = state
            check(state == dict(baseline, read=1, flagged=1, flags=17, unread=0, unseen=0),
                  "reopen differs from expected local-only state")
            check(db.execute("PRAGMA integrity_check").fetchone()[0] == "ok", "corrupt fixture")
            db.execute("UPDATE messages SET read=0, flagged=0, flags=flags&~17 WHERE ROWID=42")
            db.commit()
            check(snapshot(db) == baseline, "counter reversal failed")
    return {"synthetic_only": True, "local_write_approved": False,
            "triggers_replayed": len(definitions[1]), "observations": results}


if __name__ == "__main__":
    print(json.dumps(verify(), sort_keys=True))
