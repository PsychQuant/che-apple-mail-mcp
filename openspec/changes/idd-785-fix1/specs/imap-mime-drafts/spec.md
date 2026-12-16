## MODIFIED Requirements

### Requirement: The plain-text alternative leaves out comments and hidden elements

The plain-text alternative that explicit IMAP `create_draft` derives from an HTML body SHALL NOT contain the text of an HTML comment, of a `script`, `style` or `title` element, of a `head` element or of a `template` element, and SHALL keep the visible text that follows them. A comment SHALL end at the first `-->` whose two hyphens may be the hyphens of the comment's own opening, so that `<!-->` and `<!--->` are empty comments, whatever other characters the comment holds; a comment without an end SHALL hide the rest of the input. The content of a `script`, `style` or `title` element SHALL NOT be read as markup and SHALL end at the first end tag of that element, whatever `<`, `>`, comment openings and quote characters it holds; the name in that end tag SHALL be followed by an HTML space character, `/` or `>`. The legacy form in which an end tag inside a comment-wrapped `script` does not end the element is not recognised: the content ends at the first end tag. Inside an `svg` or `math` element, a self-closed `script`, `style` or `title` tag SHALL have no content. A `template` element SHALL hide its content also inside a `head` element or another `template`, and an end tag SHALL end only the innermost hidden element of that name. Element names SHALL be matched without regard to ASCII letter case. A `>` inside a quoted attribute value SHALL NOT end a tag, an end tag included. An HTML body that is not empty and has no visible text SHALL be refused before any connection is opened.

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
| `<style>p > a { content: "'" } a<b {}</style>ok` | `ok` |
| `<script>s = "<a"; t = 1</script>ok` | `ok` |
| `<script>a</scripts>b</SCRIPT >ok` | `ok` |
| `<head><title>t</title><script>x = "</head>"</script></head>body` | `body` |
| `a<!-- b` | `a` |
| `<!-->x` | `x` |
| `<p title="a > b">c</p>` | `c` |
| `1 < 2 and 3 > 2` | `1 < 2 and 3 > 2` |
| `<!DOCTYPE html><p>x</p>` | `x` |
| `<!--->x` | `x` |
| `<head><title>Using <script> tags</title></head><body>Visible</body>` | `Visible` |
| `<head><title>Notes <!-- draft</title></head>visible` | `visible` |
| `<head><title>x </head>hidden</title></head>shown` | `shown` |
| `<title>t</title>shown` | `shown` |
| `<style>p{}</style data-note="a > b">shown` | `shown` |
| `<head><template></head>hidden</template></head>shown` | `shown` |
| `<template><svg><style/></svg></template><p>shown</p>` | `shown` |
| `<script><!--<script></script>rest` | `rest` |

- **WHEN** the plain-text alternative is derived from the HTML body in the row
- **THEN** it is the text in the second column

#### Scenario: The HTML body has no visible text

- **WHEN** the HTML body holds only hidden content
- **THEN** the draft is refused and no connection is opened

##### Example: Bodies without visible text

| HTML body |
| --- |
| `<template>preview</template>` |
| `<!-- only a comment -->` |
| `<head><title>t</title></head>` |

- **WHEN** `create_draft` runs with `transport: "imap"`, `format: "html"` and the body in the row
- **THEN** the call is refused, no credential is read and no connection is opened
