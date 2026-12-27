#!/usr/bin/env python3
"""Check documented GitHub marketplace membership; never run installation commands."""
import argparse
import html
import json
import os
import stat
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile
import time

MAX_BYTES = 1_048_576
MAX_LINE_BYTES = 65_536
NAME = re.compile(r'[A-Za-z0-9_.-]+\Z')
OPTION_VALUES = 8
FENCE = re.compile(r'\s{0,3}(`{3,}|~{3,})([\w-]*)\s*')
REPO = re.compile(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\Z')

class Invalid(Exception):
    """Definite documentation/source resolution failure (exit 1)."""

class Uncertain(Exception):
    """Resolution could not be established (exit 2), never a pass."""

def repository(value):
    if value.startswith('https://github.com/'):
        value = value[len('https://github.com/'):].removesuffix('.git')
    if not REPO.fullmatch(value) or any(part in ('.', '..') for part in value.split('/')):
        raise Invalid('unsupported marketplace source; use GitHub owner/repository or HTTPS repository URL')
    return value

def shell_comment_prefix(line):
    """Strip only word-boundary, unquoted shell comments; keep in-word #."""
    quote = None
    escaped = False
    for index, char in enumerate(line):
        if escaped:
            escaped = False
        elif char == "\\" and quote != "'":
            escaped = True
        elif quote:
            if char == quote:
                quote = None
        elif char in ("'", '"'):
            quote = char
        elif char == '#' and (index == 0 or line[index - 1].isspace()):
            return line[:index]
    return line


def is_literal_cli(word):
    return word.casefold() == '/plugin' or word.rsplit('/', 1)[-1].casefold() == 'claude'


def has_install_words(words):
    """Conservative linear candidate scan, separate from exact acceptance."""
    plugin = marketplace = False
    for word in words:
        word = word.casefold()
        if word in ('plugin', '/plugin'):
            plugin = True
        elif plugin and word == 'marketplace':
            marketplace = True
        elif plugin and (word == 'install' or (marketplace and word == 'add')):
            return True
    return False


def looks_like_install(line, depth=0):
    text = shell_comment_prefix(line)
    dollar_quoted = "$'" in text or '$"' in text
    if dollar_quoted and re.search(r'claude|/plugin|plugin\s+(?:install|marketplace\s+add)', text):
        raise Invalid('Dollar-quoted installation-looking commands are unsupported')
    try:
        lexer = shlex.shlex(text, posix=True, punctuation_chars='();&|<>')
        lexer.whitespace_split = True
        lexer.commenters = ''
        words = list(lexer)
    except ValueError:
        # Malformed quotes must not hide an installation-looking command.
        text = text.replace('"', '').replace("'", '').replace('`', '')
        pieces = re.split(r'[\s();&|<>]+', text)
        if not any(is_literal_cli(piece) for piece in pieces):
            return False
        if any(piece in ('plugin', '/plugin') for piece in pieces) and any(ch in text for ch in '<>'):
            raise Invalid('redirected plugin commands are unsupported')
        return has_install_words(pieces)
    # Shell wrappers may carry another literal command as one quoted argument.
    # Parse only those strings, never evaluate variables or execute the wrapper.
    if depth < 6:
        for word in words:
            if word != text and any(ch in word for ch in (' ', '\t', '\n', '"', "'", '(')):
                if looks_like_install(word, depth + 1):
                    return True
    elif any(word != text and ('claude' in word or '/plugin' in word) for word in words):
        raise Invalid('nested installation command exceeds inspection depth')
    cli_words = [word.strip('`').lstrip('$') for word in words]
    has_cli = any(is_literal_cli(word) for word in cli_words)
    if has_cli and dollar_quoted:
        raise Invalid('Dollar-quoted CLI arguments are unsupported')
    if not has_cli:
        return False  # Ordinary prose such as 'the plugin install step'.
    # Shell quoting can split a keyword (plu"gin") or quote it entirely.
    # Inspect parsed words rather than requiring the raw spelling to match.
    normalized = ['plugin' if word.strip('`').lstrip('$') == '/plugin' else word.strip('`').lstrip('$') for word in words]
    # Redirections can occur between any command words. Reject this literal
    # plugin form rather than trying to reconstruct shell execution order.
    if 'plugin' in normalized and any('<' in word or '>' in word for word in words):
        raise Invalid('redirected plugin commands are unsupported')
    if has_install_words(normalized):
        return True
    # Strings passed to wrappers (e.g. sh -c) are unsupported, not ignored.
    return any(re.search(r'(?<![\w-])/?plugin\s+(?:install|marketplace\s+add)\b', word) for word in words)


def line_parts(line):
    """A Markdown line as (text, is code span) parts. A span runs from a run of backticks to the next run of the same
    length; a run without a partner is text."""
    runs = [(match.start(), match.end()) for match in re.finditer(r'`+', line)]
    following, closes = {}, [None] * len(runs)
    for index in range(len(runs) - 1, -1, -1):
        length = runs[index][1] - runs[index][0]
        closes[index] = following.get(length)
        following[length] = index
    parts, position, index = [], 0, 0
    while index < len(runs):
        if closes[index] is None:
            index += 1
            continue
        start, end = runs[index], runs[closes[index]]
        parts += [(line[position:start[0]], False), (line[start[1]:end[0]], True)]
        position, index = end[1], closes[index] + 1
    return parts + [(line[position:], False)]


def quoted_values_as_words(span):
    """A code span with every quoted string that has more than a word in it written as one word. None when the quotes
    do not pair within the span: one is left over, or a string would start with a space, as between the end of one
    quoted value and the start of the next (`now" plugin -p "do`)."""
    paired = True

    def value(match):
        nonlocal paired
        inner = match[2] if match[1] else match[4]
        if inner is None or inner[:1].isspace() and inner.strip():
            paired = False
            return ''
        if not re.search(r'[\s();&|<>]', inner):
            return re.sub(r'[\'"]', '', inner)
        return '$value' if '$' in inner else '--value' if inner.startswith('-') else 'value'
    # The last alternative takes a quote without a partner and all behind it at once, so the scan stays linear.
    text = re.sub(r'(\')([^\']*)\'|(")((?:\\.|[^"\\])*)"|[\'"].*', value, span)
    return text if paired else None


def command_words(text):
    """The words of a piece of a line, with quote characters dropped and redirections and operators set apart."""
    text = re.sub(r'[`\'"\\]', '', html.unescape(text)).casefold()   # `claude&nbsp;plugin` is copied as a command
    text = re.sub(r'\[(?=-)', ' ', text)                               # usage notation: claude [--scope user] plugin
    # `<` and `>` may be a redirection, which stands with its target between any two words, or Markdown and
    # HTML (a quote mark, a tag, an arrow), where the next word is the command itself. Reading them as an
    # option covers both: the word after an option may be its value or a command word. A `{name}` before it is the
    # file descriptor variable of bash and zsh.
    text = re.sub(r'(?:(?<!\w)\d+|\{\w+\})?&?[<>]+&?', ' -r ', text)
    return re.sub(r'([();&|]+)', r' \1 ', text).split()  # an operator ends a command


def line_has_install(line):
    """Whether a line outside a code fence holds an installation command (#827).

    Such a line is Markdown, not shell: an apostrophe in it is usually punctuation. Lexing it as shell made the
    answer depend on how many apostrophes it had. The rule instead:

    1. The command words must follow each other the way a command writes them: the CLI word, `plugin`, then `install`
       or `marketplace add`, with only options and their values, expansions or redirections between them. The same
       words spread over a sentence are prose.
    2. The line is read as one sequence of words. Backticks do not end a command: `claude plugin` install x is one.
    3. Quote characters in the text are dropped, never paired. In a code span they pair within the span, and a quoted
       string is one word. A span whose quotes do not pair is read as text.
       Not covered: a span that starts inside one quoted value and ends inside another, with a quoted word between.
    4. After an option, up to OPTION_VALUES words may be its value. Such a value may hold a command word
       (`--plugin-dir plugin`), so there a command word adds to what may come next and takes nothing away. The end of
       a code span ends that part: what follows may still be the value of an option in the span, but from there on
       `plugin` and `install` must stand together, or `claude --help` before a sentence would make it a command.
    5. A span behind a command word may be a command substitution, so the word behind it may go on with the command.
       Not covered: a substitution inside a longer span.
    6. A span is also read as shell by itself, as in a fence. In the text a `#` starts no comment.
    """
    text = re.sub(r'[`\'"\\]', '', line).casefold()
    # A dollar sign alone in quotes ('$', "$") names the prompt; any other `$'` or `$"` may open a shell string
    # whose escapes are not decoded here. The CLI word is looked for without quotes, as in clau"de".
    quoted = re.sub(r"""(?<![\w$'"])(['"])\$\1(?![\w$'"])""", ' ', line)
    if re.search(r"\$['\"]", quoted) and (re.search(r'claude|/plugin|plugin\s+(?:install|marketplace\s+add)', line)
                                         or any(is_literal_cli(word) for word in re.split(r'[\s();&|<>]+', text))):
        raise Invalid('Dollar-quoted installation-looking commands are unsupported')
    after = {'plugin': ('install', 'marketplace'), 'marketplace': ('add',)}
    # `expected` maps what may come next once a CLI word was seen to the number of other words that may still stand
    # before it. `values` is what is left of the value of the last option (rule 4).
    expected, values = {}, 0
    for part, is_span in line_parts(line):
        shell = quoted_values_as_words(part) if is_span else None
        before = dict(expected)
        if is_span and looks_like_install(part):
            return True
        for written in command_words(part if shell is None else shell):
            word = written.lstrip('$')
            if is_literal_cli(word):
                if not expected:
                    values = 0   # what stands before the command (a quote mark, a tag, `env -u X`) is not its option
                following = after['plugin'] if word == '/plugin' else ('plugin',)
            elif word in expected:
                if word in ('install', 'add'):
                    return True
                following = after[word]
            else:
                if '$' in written or re.fullmatch(r'--?\w\S*|--', word):
                    values = OPTION_VALUES
                    expected = dict.fromkeys(expected, OPTION_VALUES)
                elif re.fullmatch(r'[();&|]+', word):
                    # It costs no word: it may have stood inside the quotes of a value.
                    expected = {name: left for name, left in expected.items() if left}
                else:
                    values = max(values - 1, 0)
                    expected = {name: left - 1 for name, left in expected.items() if left}
                continue
            values = max(values - 1, 0)
            expected = {name: left - 1 for name, left in expected.items() if left}
            for name in following:
                expected[name] = max(expected.get(name, 0), values)
        if shell is not None:
            values = 0
            for name, left in before.items():
                expected[name] = max(expected.get(name, 0), left)
    return False


def lines_outside_fences(lines):
    """For each line, whether it is Markdown text: not a fence marker and not inside a fence."""
    fence, outside = None, []
    for line in lines:
        mark = FENCE.fullmatch(line)
        outside.append(fence is None and not mark)
        if mark:
            token, language = mark.groups()
            if fence is None:
                fence = token
            elif token[0] == fence[0] and len(token) >= len(fence) and not language:
                fence = None
    return outside


def commands(readme):
    if len(readme.encode('utf-8')) > MAX_BYTES:
        raise Invalid('README exceeds 1 MiB')
    readme = readme.replace('\r\n', '\n')
    if re.search(r'[\x00-\x08\x0b-\x1f\x7f-\x9f\u2028\u2029]', readme):
        raise Invalid('README contains unsupported control or line-separator characters')
    lines = readme.split('\n')
    if any(len(line.encode('utf-8')) > MAX_LINE_BYTES for line in lines):
        raise Invalid('README line exceeds 64 KiB inspection limit')
    # Detect unsupported shell continuation as a logical line, but never
    # accept the joined text as executable syntax (quotes may change meaning).
    outside = lines_outside_fences(lines)
    pending, continued, inspect = '', False, looks_like_install
    for line, prose in zip(lines, outside):
        if not continued:
            inspect = line_has_install if prose else looks_like_install
        pending += line
        if len(pending.encode('utf-8')) > MAX_LINE_BYTES:
            raise Invalid('README continued line exceeds 64 KiB inspection limit')
        if line.endswith('\\'):
            pending = pending[:-1]
            continued = True
            continue
        if continued and inspect(pending):
            raise Invalid('unsupported continued installation command; use a single line')
        pending, continued = '', False
    if continued and inspect(pending):
        raise Invalid('unfinished installation continuation')
    fence = None
    shell = False
    result = []
    for number, line in enumerate(lines, 1):
        mark = FENCE.fullmatch(line)
        if mark:
            token, language = mark.groups()
            if fence is None:
                fence = token
                shell = language in ('', 'bash', 'sh', 'shell', 'zsh', 'console', 'shellsession')
            elif token[0] == fence[0] and len(token) >= len(fence) and not language:
                fence = None
            continue
        if fence is None:
            if line_has_install(line):
                raise Invalid(f'README:{number}: installation instruction outside a supported fence')
            continue
        line = re.sub(r'^\s*\$\s+', '', line).strip()
        candidate = shell_comment_prefix(line)
        if not looks_like_install(candidate):
            continue
        if not shell:
            raise Invalid(f'README:{number}: installation instruction in unsupported fence language')
        try:
            words = shlex.split(shell_comment_prefix(line), comments=False)
        except ValueError as exc:
            raise Invalid(f'README:{number}: malformed command: {exc}') from exc
        if words[0] == '/plugin':
            words = ['claude', 'plugin'] + words[1:]
        if words[:4] == ['claude', 'plugin', 'marketplace', 'add'] and len(words) == 5:
            result.append(('add', repository(words[4]), number))
        elif words[:3] == ['claude', 'plugin', 'install'] and len(words) == 4:
            parts = words[3].split('@')
            if len(parts) != 2 or not all(NAME.fullmatch(p) for p in parts):
                raise Invalid(f'README:{number}: install must name plugin@marketplace')
            result.append(('install', words[3], number))
        else:
            raise Invalid(f'README:{number}: unsupported plugin command; update the checker before changing syntax')
    if fence is not None:
        raise Invalid('README has an unterminated fenced code block')
    if not any(k == 'add' for k, _, _ in result) or not any(k == 'install' for k, _, _ in result):
        raise Invalid('README must contain fenced marketplace add and plugin install instructions')
    if len({v.lower() for k, v, _ in result if k == 'add'}) > 8:
        raise Invalid('more than 8 marketplace sources; review checker budget')
    return result

class ManifestObject(dict):
    def __init__(self, pairs):
        super().__init__()
        self.duplicates = set()
        for key, value in pairs:
            if key in self:
                self.duplicates.add(key)
            self[key] = value


def decode_manifest(data, repo):
    if len(data) > MAX_BYTES:
        raise Invalid(f'{repo}: manifest exceeds 1 MiB')
    try:
        value = json.loads(data.decode('utf-8'), object_pairs_hook=ManifestObject)
    except (UnicodeError, ValueError, RecursionError) as exc:
        raise Invalid(f'{repo}: malformed marketplace JSON') from exc
    if not isinstance(value, dict) or not isinstance(value.get('name'), str) or not NAME.fullmatch(value['name']):
        raise Uncertain(f'{repo}: unsupported marketplace name/schema')
    if value.duplicates.intersection({'name', 'plugins'}):
        raise Uncertain(f'{repo}: ambiguous marketplace identity or plugin list')
    plugins = value.get('plugins')
    if not isinstance(plugins, list):
        raise Uncertain(f'{repo}: unsupported plugins collection')
    names, unknown_entries = {}, False
    for plugin in plugins:
        name = plugin.get('name') if isinstance(plugin, dict) else None
        if not isinstance(name, str) or not name or 'name' in getattr(plugin, 'duplicates', set()):
            unknown_entries = True
            continue
        # Unrelated entry shapes/metadata do not decide membership of our target.
        names[name] = names.get(name, 0) + 1
    return value['name'], names, unknown_entries


def require_curl():
    # 8.4.0 introduced max-filesize enforcement for unknown-length transfers.
    # https://curl.se/docs/manpage.html#--max-filesize
    try:
        result = subprocess.run(['curl', '--disable', '--version'], capture_output=True, text=True, timeout=2)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise Uncertain('curl >= 8.4.0 is required; version check unavailable') from exc
    match = re.match(r'curl (\d+)\.(\d+)\.(\d+)\b', result.stdout)
    if result.returncode or not match or tuple(map(int, match.groups())) < (8, 4, 0):
        raise Uncertain('curl >= 8.4.0 is required for a bounded unknown-length response; update curl')


def fetch_manifest(repo, deadline=None):
    repo = repository(repo)
    deadline = time.monotonic() + 40 if deadline is None else deadline
    if time.monotonic() >= deadline:
        raise Uncertain(f'{repo}: total check deadline exceeded')
    require_curl()
    url = f'https://raw.githubusercontent.com/{repo}/HEAD/.claude-plugin/marketplace.json'
    last = 'network error'
    for attempt in range(3):
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise Uncertain(f'{repo}: total check deadline exceeded')
        budget = min(10, remaining)
        with tempfile.TemporaryDirectory(prefix='install-check-') as folder:
            output = Path(folder) / 'manifest.json'
            args = ['curl', '--disable', '--silent', '--show-error', '--location', '--max-redirs', '3',
                    '--proto', '=https', '--proto-redir', '=https', '--connect-timeout', str(min(3, budget)),
                    '--max-time', str(budget), '--max-filesize', str(MAX_BYTES), '--output', str(output),
                    '--write-out', '%{http_code}', url]
            try:
                completed = subprocess.run(args, capture_output=True, text=True, timeout=budget + 2)
            except subprocess.TimeoutExpired:
                last = 'request timeout'
            except OSError as exc:
                raise Uncertain(f'{repo}: cannot execute curl: {exc.strerror}') from exc
            else:
                status = completed.stdout.strip()
                if completed.returncode == 63 or (output.exists() and output.stat().st_size > MAX_BYTES):
                    raise Invalid(f'{repo}: manifest exceeds 1 MiB')
                if completed.returncode == 0 and status == '200':
                    if not output.is_file():
                        raise Uncertain(f'{repo}: response file missing')
                    return output.read_bytes()
                if status in ('404', '410'):
                    raise Invalid(f'{repo}: marketplace manifest HTTP {status}; update README source or restore it')
                if completed.returncode == 0 and status not in ('408', '425', '429', '500', '502', '503', '504', '403'):
                    raise Invalid(f'{repo}: unexpected HTTP {status}; marketplace could not be resolved')
                last = f'HTTP {status or "unknown"}, curl exit {completed.returncode}'
        if attempt < 2:
            pause = min(attempt + 1, max(0, deadline - time.monotonic()))
            time.sleep(pause)
    raise Uncertain(f'{repo}: resolution uncertain after 3 attempts ({last}); retry without treating this as installed')

def resolve(readme, fetch):
    marketplaces = {}
    seen_repos = {}
    resolved = []
    for kind, target, line in commands(readme):
        if kind == 'add':
            key = target.lower()
            if key in seen_repos:
                continue
            name, plugins, unknown = decode_manifest(fetch(target), target)
            if name in marketplaces:
                raise Invalid(f'README:{line}: ambiguous marketplace name {name} from multiple sources')
            marketplaces[name] = (target, plugins, unknown)
            seen_repos[key] = name
        else:
            plugin, name = target.split('@')
            if name not in marketplaces:
                raise Invalid(f'README:{line}: marketplace {name} not added under that name before install')
            repo, plugins, unknown = marketplaces[name]
            if plugins.get(plugin, 0) > 1:
                raise Invalid(f'README:{line}: ambiguous duplicate target plugin {plugin} in {repo}')
            if plugin not in plugins:
                if unknown:
                    raise Uncertain(f'{repo}: target {plugin} not confirmed; some entry names are unreadable')
                raise Invalid(f'README:{line}: plugin {plugin} missing from {name} ({repo}); update README target or restore the entry')
            resolved.append(f'{target} via {repo}')
    return resolved

def read_bounded_document(path, label):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except FileNotFoundError as exc:
        raise Invalid(f'{label} is missing') from exc
    with os.fdopen(fd, 'rb') as source:
        if not stat.S_ISREG(os.fstat(source.fileno()).st_mode):
            raise Invalid(f'{label} must be a regular file')
        data = source.read(MAX_BYTES + 1)
    if len(data) > MAX_BYTES:
        raise Invalid(f'{label} exceeds 1 MiB')
    return data


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--readme', type=Path, default=Path(__file__).resolve().parents[1] / 'README.md')
    parser.add_argument('--checkout-repo', help='Explicit PR-only repository whose manifest comes from the checkout')
    parser.add_argument('--checkout-manifest', type=Path)
    args = parser.parse_args(argv)
    try:
        readme = read_bounded_document(args.readme, 'README').decode('utf-8')
        deadline = time.monotonic() + 90
        if args.checkout_manifest is not None and not args.checkout_repo:
            raise Invalid('--checkout-manifest requires --checkout-repo')
        checkout = repository(args.checkout_repo) if args.checkout_repo else None
        def fetch(repo):
            if checkout and repo.lower() == checkout.lower():
                return read_bounded_document(args.checkout_manifest or Path(__file__).resolve().parents[1] / ".claude-plugin/marketplace.json", "checkout marketplace manifest")
            return fetch_manifest(repo, deadline)
        results = resolve(readme, fetch)
    except Invalid as exc:
        print(f'INSTALL_RESOLUTION_INVALID: {exc}', file=sys.stderr)
        return 1
    except (Uncertain, OSError, UnicodeError) as exc:
        print(f'INSTALL_RESOLUTION_UNCERTAIN: {exc}', file=sys.stderr)
        return 2
    for result in results:
        print(f'MEMBERSHIP_RESOLVED: {result}')
    if args.checkout_repo:
        print(f'Scope: checkout membership for {checkout}; remote membership for other repositories.')
    else:
        print('Scope: remote marketplace membership only.')
    print('Claude loader/install not executed or verified.')
    return 0

if __name__ == '__main__':
    raise SystemExit(main())
