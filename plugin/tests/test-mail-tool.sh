#!/bin/bash
# #900: plugin/scripts/mail-tool.sh against stand-ins for the server binary in temporary homes.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
tool="$PWD/plugin/scripts/mail-tool.sh"
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
binary="$home/bin/CheAppleMailMCP"
mkdir "$home/bin"

fail() { echo "FAIL: $*" >&2; exit 1; }
# expect STATUS TEXT ARGUMENT...: the status, and TEXT in what mail-tool.sh prints.
expect() {
  local status=$1 text=$2 output got=0
  shift 2
  output=$(echo "secret line" | HOME="$home" "$tool" "$@" 2>&1) || got=$?
  [[ $got == "$status" ]] || fail "$* ended with $got, not $status: $output"
  [[ $output == *"$text"* ]] || fail "$* did not print '$text': $output"
  [[ $output != *"STARTED"* || $status == 2 ]] || fail "$* ran the binary"
}
stand_in() {   # the text the binary holds
  printf '#!/bin/sh\n# %s\necho STARTED\nprintf "[%%s]" "$@"\ncat\nexit 2\n' "$1" > "$binary"
  chmod 755 "$binary"
}

# spectra-scenario: plugin-mail-tools / A binary without the tool / No binary, or one of an earlier version
expect 69 "is missing" --draft-review prepare
stand_in "che-apple-mail-mcp/check-installs/1"
expect 69 "too old for --draft-review" --draft-review prepare
for version in 2 10; do
  stand_in "che-apple-mail-mcp/draft-review/$version"
  expect 69 "too old for --draft-review" --draft-review prepare
done

# spectra-scenario: plugin-mail-tools / A binary with the tool / Arguments and status
stand_in "che-apple-mail-mcp/draft-review/1"
expect 2 "[--draft-review][compare][a  b][\$(x)][]" --draft-review compare "a  b" '$(x)' ""
output=$(echo "secret line" | HOME="$home" "$tool" --draft-review 2>&1) || true
[[ $output != *"secret"* ]] || fail "the tool got the standard input"

# spectra-scenario: plugin-mail-tools / A binary without the tool / A path that is no plain file
chmod 644 "$binary"
expect 69 "is missing" --draft-review
chmod 111 "$binary"
expect 69 "is missing" --draft-review
mv "$binary" "$home/other"
chmod 755 "$home/other"
ln -s "$home/other" "$binary"
expect 69 "is missing" --draft-review

expect 64 "usage" ""
expect 64 "usage" --
expect 64 "usage" draft-review
expect 64 "usage" $'--draft-review\n\n'
expect 64 "usage" '--.*'
got=0
env -u HOME "$tool" --draft-review >/dev/null 2>&1 || got=$?
[[ $got == 69 ]] || fail "without HOME it ended with $got"

# Every tool a command calls is one the server has.
calls=$(grep -ohE 'mail-tool\.sh" --[a-z-]+' plugin/commands/*.md | sed 's/.* --//' | sort -u)
[[ -n $calls ]] || fail "no command calls mail-tool.sh"
for name in $calls; do
  grep -rqF "\"che-apple-mail-mcp/$name/1\"" Sources || fail "no source has the marker of --$name"
done
echo "mail-tool: passed"
