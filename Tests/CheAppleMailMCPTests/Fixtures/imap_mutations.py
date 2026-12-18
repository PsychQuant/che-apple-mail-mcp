"""One synthetic IMAP conversation. No external addresses or real credentials."""
from pathlib import Path
import socket
import sys

directory = Path(sys.argv[1])
mode = sys.argv[2]
capabilities = "IMAP4rev1 UIDPLUS" + ("" if mode == "no-move" else " MOVE")
# What the special-use listing marks \Trash, per mode. "Hidden" is a mailbox the
# plain listing does not show.
special_trash = {"second-trash": ["Archive"], "same-trash": ["Bin"], "only-plain": [],
                 "only-special": ["Bin"], "hidden-second": ["Hidden"]}
if mode in ("broken-special", "broken-special-marked") or mode in special_trash:
    capabilities += " SPECIAL-USE"
if mode in ("odd-case-special", "odd-case-marked", "odd-case-drafts-marked"):
    # Advertised, but not in the one spelling the IMAP library matches.
    capabilities += " Special-Use"
listed = False
selected = None
source = True
copied_to = None
flags = {"\\Seen"} if mode in ("missing-flags", "missing-after") else set()
stored = False
with socket.socket() as server:
    server.bind(("127.0.0.1", 0))
    server.settimeout(12)
    server.listen(1)
    (directory / "port").write_text(str(server.getsockname()[1]))
    connection, _ = server.accept()
    with connection, connection.makefile("rb") as stream, (directory / "trace").open("w") as trace:
        connection.settimeout(12)

        def respond(*lines):
            connection.sendall(("\r\n".join(lines) + "\r\n").encode("ascii"))

        respond("* OK test server ready")
        for _ in range(96):
            raw = stream.readline(4096)
            if not raw:
                break
            tag, command = raw.decode("ascii").rstrip("\r\n").split(" ", 1)
            upper = command.upper()
            print("LOGIN" if upper.startswith("LOGIN ") else command, file=trace, flush=True)
            done = tag + " OK completed"
            if upper == "CAPABILITY":
                if mode == "broken-capability" and listed:
                    # The capability read a deletion makes after the plain listing.
                    respond(tag + " BAD unavailable")
                    continue
                respond("* CAPABILITY " + capabilities, done)
            elif upper.startswith("LOGIN ") or upper == "NOOP":
                respond(done)
            elif upper.startswith("LIST "):
                listed = True
                # Only the RFC 6154 form over every mailbox (empty reference,
                # pattern "*") is the special-use listing.
                special = upper == 'LIST "" "*" RETURN (SPECIAL-USE)'
                if "SPECIAL-USE" in upper and not special:
                    respond(tag + " BAD unexpected special-use form")
                    continue
                if mode in ("broken-special", "broken-special-marked") and special:
                    respond(tag + " BAD unavailable")
                    continue
                if special and mode in special_trash:
                    # RETURN (SPECIAL-USE) adds attributes; it does not filter.
                    names = ["INBOX", "Archive", "Bin"] + [n for n in special_trash[mode] if n == "Hidden"]
                    respond(*['* LIST (\\HasNoChildren%s) "/" "%s"'
                              % (" \\Trash" if n in special_trash[mode] else "", n) for n in names], done)
                    continue
                if mode in ("odd-case-special", "named-trash"):
                    # No role marks at all; only names that look like roles.
                    respond(*['* LIST (\\HasNoChildren) "/" "%s"' % n
                              for n in ("INBOX", "Archive", "Trash", "Drafts")], done)
                    continue
                if mode == "odd-case-drafts-marked":
                    # The plain listing marks the drafts mailbox: that decides.
                    respond('* LIST (\\HasNoChildren) "/" "INBOX"', '* LIST (\\HasNoChildren) "/" "Trash"',
                            '* LIST (\\HasNoChildren \\Drafts) "/" "Drafts"', done)
                    continue
                trash = "\\Trash" if mode not in ("no-trash", "broken-special", "only-special") else "\\HasNoChildren"
                respond('* LIST (\\HasNoChildren) "/" "INBOX"',
                        '* LIST (\\HasNoChildren) "/" "Archive"',
                        '* LIST (%s) "/" "Bin"' % trash,
                        # Names that look like roles, with no role mark (#781).
                        *(['* LIST (\\HasNoChildren) "/" "Trash"', '* LIST (\\HasNoChildren) "/" "Drafts"']
                          if mode in ("odd-case-marked", "broken-capability") else []), done)
            elif upper.startswith("SELECT "):
                selected = command.split(" ", 1)[1].strip('"')
                generation = 700 if selected == "INBOX" else 800
                present = source if selected == "INBOX" else selected == copied_to
                respond("* FLAGS (\\Seen \\Flagged \\Deleted \\Draft)",
                        "* %d EXISTS" % int(present), "* 0 RECENT",
                        "* OK [UIDVALIDITY %d] generation" % generation,
                        tag + " OK [READ-WRITE] selected")
            elif upper.startswith("UID SEARCH "):
                result = " 501" if selected == "INBOX" and source else " 601" if selected == copied_to else ""
                if "UNSEEN" in upper:
                    # SwiftMail treats an omitted FLAGS response as an empty
                    # list. A separate search must prove that interpretation.
                    if not all(key in upper for key in ("UNFLAGGED", "UNDELETED", "UNDRAFT", "UID " + result.strip())):
                        respond(tag + " BAD incomplete flag check")
                        continue
                    if flags:
                        result = ""
                respond("* SEARCH" + result, done)
            elif upper.startswith("UID FETCH "):
                uid = 501 if selected == "INBOX" else 601
                envelope = '(NIL "Fixture" NIL NIL NIL NIL NIL NIL NIL "<one@example.invalid>")'
                if mode == "missing-flags" or (mode == "missing-after" and stored):
                    respond("* 1 FETCH (UID %d ENVELOPE %s)" % (uid, envelope), done)
                else:
                    respond("* 1 FETCH (UID %d FLAGS (%s) ENVELOPE %s)" % (uid, " ".join(flags), envelope), done)
            elif upper.startswith("UID STORE 501 "):
                stored = True
                flag = "\\Seen" if "\\SEEN" in upper else "\\Flagged"
                if mode != "missing-after":
                    (flags.add if "+FLAGS" in upper else flags.discard)(flag)
                respond("* 1 FETCH (UID 501 FLAGS (%s))" % " ".join(flags), done)
            elif upper.startswith(("UID MOVE 501 ", "UID COPY 501 ")):
                copied_to = command.split(" ", 3)[3].strip('"')
                if upper.startswith("UID MOVE "):
                    source = False
                if mode == "disconnect":
                    break
                if mode == "no-receipt":
                    respond(done)
                else:
                    respond(tag + " OK [COPYUID 800 501 601] transferred")
            elif upper == "LOGOUT":
                respond("* BYE done", done)
                break
            else:
                respond(tag + " BAD unexpected command")
