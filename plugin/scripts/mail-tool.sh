#!/bin/sh
# mail-tool.sh --NAME [ARGUMENT...]: runs a command-line tool of the server binary that the plugin downloads (#900).
# A binary without the tool would start the mail server instead, so its marker is looked for in the file first.
# 69: there is no such binary, or it is too old. Any other status is the tool's own.
tool=${1-}
name=${tool#--}
case "$name" in
  "$tool" | "" | *[!a-z-]*) echo "usage: mail-tool.sh --NAME [ARGUMENT...]" >&2; exit 64 ;;
esac
case "${HOME-}" in
  /*) binary="$HOME/bin/CheAppleMailMCP" ;;
  *) echo "MAIL_TOOL_UNAVAILABLE: HOME is not an absolute path" >&2; exit 69 ;;
esac
if [ -L "$binary" ] || [ ! -f "$binary" ] || [ ! -r "$binary" ] || [ ! -x "$binary" ]; then
  echo "MAIL_TOOL_UNAVAILABLE: ~/bin/CheAppleMailMCP is missing, or is no regular file that can be read and run. Restart Claude Code so that the plugin downloads it." >&2
  exit 69
fi
if ! LC_ALL=C /usr/bin/grep -aqE "che-apple-mail-mcp/$name/1([^0-9]|\$)" "$binary"; then
  echo "MAIL_TOOL_UNAVAILABLE: the installed server is too old for $tool. Update the plugin and restart Claude Code." >&2
  exit 69
fi
exec "$binary" "$@" </dev/null
