## ADDED Requirements

### Requirement: The plain-text alternative leaves out comments and hidden elements

The plain-text alternative that explicit IMAP `create_draft` derives from an HTML body SHALL NOT contain the text of an HTML comment, of a `script` or `style` element, of a `head` element or of a `template` element, and SHALL keep the visible text that follows them. A comment SHALL end at the first `-->` after its opening, whatever characters it holds, and a comment without an end SHALL hide the rest of the input. The content of a `script` or `style` element SHALL end at that element's end tag, whatever `<`, `>` and quote characters it holds. A `template` element inside another SHALL end only its own nesting level. Element names SHALL be matched without regard to ASCII letter case. A `>` inside a quoted attribute value SHALL NOT end the tag.

#### Scenario: A comment holds a greater-than sign or an apostrophe

- **WHEN** the HTML body has a comment that holds `>` or a single apostrophe, followed by visible text
- **THEN** the alternative holds the visible text and nothing of the comment

##### Example: HTML to plain alternative

| HTML body | Plain-text alternative |
| --- | --- |
| `<p>a</p><!-- x > y -->b` | `a` then a line break then `b` |
| `<!-- don't -->visible` | `visible` |
| `<template><p>secret</p></template>shown` | `shown` |
| `<template><template>a</template>b</template>c` | `c` |
| `<TEMPLATE>x</Template>y` | `y` |
| `<templates>x</templates>` | `x` |
| `<script>if (a < b) { x("</p>") }</script>ok` | `ok` |
| `<style>p > a { content: "'" }</style>ok` | `ok` |
| `<script>s = "<a"; t = 1</script>ok` | `ok` |
| `<script>a</scripts>b</SCRIPT >ok` | `ok` |
| `<head><title>t</title><script>x = "</head>"</script></head>body` | `body` |
| `a<!-- b` | `a` |
| `<!-->x` | `x` |
| `<p title="a > b">c</p>` | `c` |
| `1 < 2 and 3 > 2` | `1 < 2 and 3 > 2` |
| `<!DOCTYPE html><p>x</p>` | `x` |

- **WHEN** the plain-text alternative is derived from the HTML body in the row
- **THEN** it is the text in the second column
