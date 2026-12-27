#!/usr/bin/env python3
"""Check that server.json, the MCP registry entry, names the release being made (#796).

server.json states the version in the entry's own `version`, in each package's `version`, and in each
package's download address: in the tag, and in the file name when that carries one. It stayed at 2.17.0
from then until 6.2.0, because nothing compared it with the release.

Usage:
    check-server-json.py VERSION [PATH]    exit 0 iff every version in PATH (default server.json) is VERSION

`fileSha256` is not checked: it is the hash of a signed file that does not exist before the release. Set it
after the release, from the .sha256 file that release.sh writes; clients compare it with what they download.
"""
import json
import re
import sys
from urllib.parse import urlsplit

# The whole path of the address, /OWNER/REPO/releases/download/vVERSION/FILE: a client never sends the fragment, and a query names nothing.
ADDRESS = re.compile(r'/[^/]+/[^/]+/releases/download/v([^/]*)/([^/]+)')
FILE_VERSION = re.compile(r'[0-9]+(?:\.[0-9]+){2}(?:-(?:alpha|beta|rc)(?:[.-]?[0-9]+)*)?')


def address_path(address):
    """The path of a download address; empty for anything that is not one."""
    try:
        return urlsplit(address).path if isinstance(address, str) else ''
    except ValueError:
        return ''


def problems(entry, want):
    """One line for every place that does not say `want`; empty when they all do."""
    if not isinstance(entry, dict):
        return ['the top level is not an object']
    found = [('version', entry.get('version'))]
    packages = entry.get('packages')
    if not isinstance(packages, list) or not packages:
        return ['packages is missing or empty']
    for number, package in enumerate(packages):
        where = f'packages[{number}]'
        if not isinstance(package, dict):
            return [f'{where} is not an object']
        found.append((f'{where}.version', package.get('version')))
        address = package.get('identifier')
        parts = ADDRESS.fullmatch(address_path(address))
        found.append((f'the release tag in {where}.identifier', parts.group(1) if parts else None))
        for in_name in FILE_VERSION.findall(parts.group(2)) if parts else []:
            found.append((f'the file name in {where}.identifier', in_name))
    # repr, so that a stray newline or NUL in a value is visible.
    return [f'{where} is {got!r}, releasing {want!r}' for where, got in found if got != want]


def main(argv):
    if len(argv) not in (2, 3):
        print(__doc__, file=sys.stderr)
        return 2
    path = argv[2] if len(argv) == 3 else 'server.json'
    try:
        with open(path, encoding='utf-8') as fh:
            entry = json.load(fh)
    except (OSError, ValueError) as error:
        print(f'    could not read {path}: {error}', file=sys.stderr)
        return 2
    found = problems(entry, argv[1])
    for line in found:
        print(f'    {path}: {line}', file=sys.stderr)
    return 1 if found else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
