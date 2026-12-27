# HTMX.jl

A small, focused Julia package for building HTML — designed for [HTMX](https://htmx.org)- and [Hyperscript](https://hyperscript.org)-powered apps. It owns a compact immutable HTML node primitive and provides:

- a tag-based builder (`h.div(...)`, `h.button(...)`, …)
- ergonomic attribute syntax: `hx_get` → `hx-get`, `nothing`/`false` omitted, `true` as `"true"`
- escape-by-default text children and attribute values, with explicit `Raw(...)` for complete trusted markup or program bytes
- HTMX [out-of-band swap](https://htmx.org/attributes/hx-swap-oob/) helpers via [`auto`](#Converting-arbitrary-Julia-values-to-HTML), including the table-element `<template>` workaround
- `_"…"` literals for embedding Hyperscript snippets into the `_` attribute
- Markdown written from HTML nodes (`show(io, MIME"text/markdown"(), node)`) and HTML nodes built from Markdown ([`md_to_node`](#Building-HTML-from-Markdown))

The package surface is intentionally tiny — six exports and three MIME renderers (HTML, Markdown and [Hyperview XML](#Hyperview-XML)). If you want app scaffolding (routes, OOB helpers, app-level state), see [HTMXObjects.jl](https://github.com/nsiccha/HTMXObjects.jl), which builds on top.

## Cheat sheet

```julia
using HTMX                                            # exports h, Node, Raw, auto, @__str, md_to_node

h.div(class="card")(h.h1("Hello"), h.p("world"))      # build nodes
h.button(hx_get="/click", hx_target="#out")("Go")     # HTMX attributes (underscore→hyphen)
h.input(type="checkbox", checked=true, disabled=false) # nothing/false omitted; true → checked="true"
h.ul([h.li(x) for x in items])                        # vector children are flattened (no `...` needed)
h.dl([(h.dt(k), h.dd(v)) for (k, v) in terms])       # so are tuples and generators, at any depth
h.p("Total", done ? h.small(" (final)") : nothing)    # a `nothing` child is dropped

h.button(_"on click toggle .open on #menu")("Menu")  # Hyperscript snippet → `_` attribute

auto(node;     wrap=string)                           # render as HTML string
auto(content => "out-id"; wrap=string)                # OOB swap target
auto([a, b];   wrap=string)                           # multiple nodes, joined with newlines

md_to_node("**bold**")                                # Markdown string → h.* tree
sprint(show, MIME"text/markdown"(), node)             # h.* tree → Markdown
```

## Building HTML with `h`

`h.tagname(args...; kwargs...)` (preferred) or `h(:tagname, args...; kwargs...)` returns a [`Node`](#The-Node-type). Keyword arguments are attributes; positional arguments are children.

```julia
julia> h.div(class="container")(h.h1("Hello"), h.p("world"))
```
```html
<div class="container"><h1>Hello</h1><p>world</p></div>
```

### Attribute conventions

| You write     | Rendered as                   |
|---------------|-------------------------------|
| `hx_get="/x"` | `hx-get="/x"` (underscores → hyphens) |
| `attr=nothing`| omitted                       |
| `attr=false`  | omitted                       |
| `attr=true`   | `attr="true"` (browsers treat as truthy) |
| `attr=v`      | HTML-escaped `string(v)`           |

```julia
julia> h.input(type="checkbox", checked=true, disabled=false, value=42)
```
```html
<input type="checkbox" checked="true" value="42">
```

### Children

Positional arguments are children. Vector-valued positional arguments are flattened, so list comprehensions splice naturally:

```julia
items = ["apple", "banana", "cherry"]
h.ul([h.li(it) for it in items])
```
```html
<ul><li>apple</li><li>banana</li><li>cherry</li></ul>
```

A tuple or a generator holds children the same way, and so does a vector
inside the children, at any depth. A list of `(term, definition)` pairs is a
definition list, and a generator needs no brackets:

```julia
terms = [("htmx", "HTML over the wire"), ("Pico", "minimal CSS")]
h.dl([(h.dt(t), h.dd(d)) for (t, d) in terms])
h.ul(h.li(it) for it in items)
```
```html
<dl><dt>htmx</dt><dd>HTML over the wire</dd><dt>Pico</dt><dd>minimal CSS</dd></dl>
<ul><li>apple</li><li>banana</li><li>cherry</li></ul>
```

A `nothing` child, or a `nothing` element of a vector, tuple or generator, is dropped, the
same way a `nothing` attribute is omitted. So an optional child is written the
usual Julia way, and the HTML, Markdown and HXML output carry no trace of it:

```julia
h.div("Offers close", late ? h.strong(" (no bid from us)") : nothing)
```
```html
<div>Offers close</div>
```

Calling an existing node returns a **new** node with the additional children/attributes — the original is unchanged:

```julia
base    = h.div(class="card")
withbody = base(h.p("body"))            # new: <div class="card"><p>body</p></div>
themed   = base(class="card dark")      # new: <div class="card dark"></div>
```

### Escaping and trusted raw content

Ordinary text children and attribute values escape `&`, `"`, `'`, `<`, and `>`
when the node renders. Pass data directly; pre-escaping it would produce visible
entity text:

```julia
h.p("<b>A&B</b>")
# <p>&lt;b&gt;A&amp;B&lt;/b&gt;</p>

h.div(title="A & \"B\"")
# <div title="A &amp; &quot;B&quot;"></div>
```

Nested `Node`s and other values with their own `text/html` renderer remain
structural HTML. For complete server-owned markup, JavaScript, or CSS bytes,
use the exported `Raw` wrapper explicitly:

```julia
h.div(Raw("<em>trusted markup</em>"))
# <div><em>trusted markup</em></div>

h.script(Raw("if (a < b && ready) start()"))
# <script>if (a < b && ready) start()</script>
```

`Raw` is a trust assertion, not a sanitizer or a JavaScript/CSS-context
escaper. Never interpolate untrusted values into its payload. It only opts out
for node children; attribute values are always escaped.

`HTMX.unescape(s)` (public, not exported) goes the other way. It decodes the
character references in text or an attribute value taken from rendered HTML,
each of them once:

```julia
HTMX.unescape("/plot?a=1&amp;b=2")
# "/plot?a=1&b=2"
```

### Void elements

Void HTML elements (`<input>`, `<br>`, `<img>`, `<meta>`, `<link>`, …) are rendered without a closing tag automatically.

## The `Node` type

`Node` is HTMX.jl's immutable `tag` / `attrs` / `children` primitive. Useful properties:

- **Renderable** as `text/html` — `show(io, MIME"text/html"(), n)` produces a string ready to send to the browser. Web frameworks like HTMXObjects.jl/Oxygen call this when serializing responses.
- **Renderable** as `text/markdown` — see [Markdown rendering](#Rendering-HTML-as-Markdown).
- **Renderable** as Hyperview XML — `repr("application/vnd.hyperview+xml", h.p("A & B"))` returns the fragment `<text style="p">A &amp; B</text>`.
- **Callable** — `n(more_children...; more_attrs...)` returns a *new* node with the children appended and the attributes merged.
- **Inspectable** — `HTMX.tag(n)`, `HTMX.attrs(n)`, and `HTMX.children(n)` expose its plain data fields.

### Hyperview XML

For several Hyperview fragments, render an array with element type `Node`.
Wrap mixed siblings in `h.div(xs)` or use `h.span(text)` for inline text.
HTMX escapes ordinary children, including numbers and `Raw` HTML. A child's
own `show(io, MIME"application/vnd.hyperview+xml"(), child)` method can supply
XML directly. Julia passes a top-level string through `repr` unchanged, so
put text in a node when it needs escaping.

An element's `hx-*` request becomes a `<behavior>` for each event that
`hx-trigger` lists:

| htmx | Hyperview |
|------|-----------|
| no `hx-trigger`, or `click` | `trigger="press"` |
| `every 2s` | `trigger="interval" delay="2000"` |
| `revealed`, `intersect` | `trigger="visible"` |
| any other event, such as `load` | the same name |
| the `delay:500ms` modifier | `delay="500"` |
| other modifiers, and filters such as `[ctrlKey]` | left out |
| `hx-swap="outerHTML"`, with or without modifiers | `action="replace"` |

A checked `input` is a `<switch value="on">`, and `<option selected>` starts
selected.

## Embedding Hyperscript with `_"…"`

[Hyperscript](https://hyperscript.org/) snippets normally live in the `_` attribute (e.g. `<button _="on click toggle .open on #menu">`). Because `_` is not a valid Julia kwarg name, HTMX.jl exposes a string subtype `HyperscriptString` and a `_"…"` literal macro for it.

Pass any number of `HyperscriptString` children to a node. They are pulled out of the children list at render time and concatenated (newline-separated) into the `_` attribute:

```julia
h.button("Toggle menu",
    _"on click toggle .open on #menu",
    _"on mouseenter add .hover end",
)
```
```html
<button _="on click toggle .open on #menu
on mouseenter add .hover end">Toggle menu</button>
```

Interpolation and escapes are those of an ordinary string: `_"add .on to #$id"` inserts `id`, and `\$` is a dollar sign. Write quotes as `\"`, or use triple quotes: `_"""put "hi" into me"""`.

`HyperscriptString` is a real `AbstractString`, so it works with `*`, `string(...)`, interpolation, and any function expecting a string. Concatenation via `*` of two `HyperscriptString`s preserves the type.

## Converting arbitrary Julia values to HTML

```julia
auto(x; wrap)
```

Convert `x` to an HTML string and apply `wrap` to the result. The `wrap` keyword is mandatory — use `wrap = string` (or `wrap = identity`) when calling directly; web frameworks built on top of HTMX.jl typically inject their own wrapper for things like flash messages or layout.

The `AbstractString` overload is an intentional direct-response pass-through; it
does not create a `Node` and therefore does not escape. Use `h.*` when rendering
data as HTML text.

| Input                 | Behaviour                                                                  |
|-----------------------|----------------------------------------------------------------------------|
| `AbstractString`      | passed straight to `wrap`                                                  |
| `AbstractArray`       | each element `auto`'d (with `wrap=identity`) and joined with newlines, then `wrap`'d once |
| `Pair(content, id)`   | wrapped as an HTMX out-of-band swap (see below)                            |
| anything else         | rendered via `repr("text/html", x)` — i.e. `Node`, anything with a custom `Base.show(io, ::MIME"text/html", x)`, etc. |

```julia
julia> auto("<b>raw</b>"; wrap=string)
"<b>raw</b>"

julia> auto([h.li("a"), h.li("b")]; wrap=string)
"<li>a</li>\n<li>b</li>"

julia> auto(h.div(h.p("hi")); wrap=string)
"<div><p>hi</p></div>"
```

### Out-of-band swaps

A `Pair(content, id)` produces an HTMX [`hx-swap-oob`](https://htmx.org/attributes/hx-swap-oob/) target — the perfect way to update an unrelated part of the page in the same response:

```julia
auto(h.span("42") => "live-counter"; wrap=string)
# <span id="live-counter" hx-swap-oob="true">42</span>
```

If `content` is a `Node`, the `id` and `hx-swap-oob` attributes are merged in directly. If it's anything else, it's wrapped in a `<div>`:

```julia
auto("just text" => "msg"; wrap=string)
# <div id="msg" hx-swap-oob="true">just text</div>
```

To swap *several* OOB targets at once, build an array of pairs (or pairs interleaved with regular nodes) and let `auto`'s array handling do the joining:

```julia
auto([primary_response,
      h.span("42") => "live-counter",
      h.span("ok") => "status"];
     wrap=string)
```

A pair is swapped out of band when it is the value you pass to `auto` or an element of an array you pass. As a child of a node it is already in its place, so it is the same element with its `id` and nothing else. One value can then answer an HTMX request and fill a full page:

```julia
answer = [h.p("saved"), h.section("rows") => "results"]
auto(answer; wrap=string)
# <p>saved</p>
# <section id="results" hx-swap-oob="true">rows</section>
auto(h.main(answer); wrap=string)
# <main><p>saved</p><section id="results">rows</section></main>
```

A pair of plain values, such as `h.td("a" => 1)`, is data and is written as its text.

### Table-element OOB workaround

Browsers' `innerHTML` parser silently strips bare `<tr>`/`<td>`/`<th>`/`<thead>`/`<tbody>`/`<tfoot>`/`<caption>`/`<colgroup>`/`<col>` elements that lack a proper parent context. When the OOB content is one of these, `auto` automatically wraps it in a `<template>`, which HTMX understands and unwraps on swap:

```julia
auto(h.tr(h.td("row 5")) => "row-5"; wrap=string)
```
```html
<template><tr id="row-5" hx-swap-oob="true"><td>row 5</td></tr></template>
```

This is an easy thing to forget — that's why it's automatic.

## Markdown rendering

`Node`s are renderable both as `text/html` *and* as `text/markdown`. The latter walks the node tree and emits per-tag Markdown — useful for piping a generated page through an LLM, an agent, a `Markdown.parse` consumer, or any other Markdown-aware tool.

### Rendering HTML as Markdown

HTMX provides Markdown display for a `Node` and for arrays with element type
`Node`. Ordinary Julia data keeps its usual display. To render mixed children
as siblings, wrap them in `h.div(xs)`. Use the same wrapper for a `Vector{Any}`
even when all its entries are nodes.

```julia
repr("text/markdown", [h.div("a"), h.div("b")])  # "a\n\nb"
xs = Any["lead ", h.strong("bold"), " ", 2.5]
repr("text/markdown", h.div(xs))                 # "lead **bold** 2.5"
```

For a complete article, the renderer walks the node tree and formats each tag.

```julia
node = h.article(
    h.header("Notes"),
    h.h2("Today"),
    h.ul(h.li("first"), h.li("second")),
    h.p("a paragraph"),
)
print(sprint(show, MIME"text/markdown"(), node))
```
```text
---

### Notes
## Today
- first
- second

a paragraph
```

The `---` divider before `<article>`/`<section>` is intentional: it gives a Markdown reader a clear seam between semantic blocks. Where it is not wanted, such as Markdown that becomes a PDF (Pandoc reads `---` as a horizontal rule), `HTMX.with_markdown_seams(f, false)` (public, not exported) writes every `<article>` and `<section>` inside `f()` as a `<div>` is, with no seam. Their linked `id` and `lang` are written as with the seam, and an `<hr>` still writes `---`. The setting is a scoped value, so it reaches every Markdown render inside `f`, including a fresh `repr("text/markdown", x)` in a value's own `show`. A nested `with_markdown_seams(g, true)` writes the seam again, and `HTMX.markdown_seams()` reads the current setting:

```julia
HTMX.with_markdown_seams(false) do
    repr("text/markdown", h.div("intro", h.section(h.p("x"))))
end   # "intro\n\nx\n\n", where the default writes "intro\n\n---\n\nx\n\n\n"
```

A table that a pipe table cannot hold (a header of several rows, a `colspan` or `rowspan` above 1, a row wider than the header) is written on its full column grid, so every cell stays in its column in GFM, Pandoc and Julia's `Markdown` alike: one header row in which each column joins the header cells over it with `" / "`, and empty cells where a body cell spans, which `md_to_node` reads back as a colspan. Inside `HTMX.with_markdown_grid_tables(f, true)` (public, not exported) such a table is a Pandoc grid table instead, with its header rows and spans as in the HTML. Pandoc, and so Quarto for a PDF, reads it; GFM and Julia's `Markdown` show it as text. Like the seam setting it is a scoped value, and `HTMX.markdown_grid_tables()` reads it. A table a pipe table holds is the same either way:

```julia
t = h.table(h.thead(h.tr(h.th("Group"; colspan=2)), h.tr(h.th("a"), h.th("b"))),
            h.tbody(h.tr(h.td("1"), h.td("2"))))
repr("text/markdown", t)
# "| Group / a | Group / b |\n| --- | --- |\n| 1 | 2 |\n\n"
HTMX.with_markdown_grid_tables(() -> repr("text/markdown", t), true)
# "+---+---+\n| Group |\n+---+---+\n| a | b |\n+===+===+\n| 1 | 2 |\n+---+---+\n\n"
```

A table's Markdown marks the alignment of its columns: `--:` right, `:-:` centered, `:--` left. A Markdown column has one alignment, so it takes the one all its body cells have, or its header's when they state none. A column whose body cells differ, or that states nothing, keeps `---`. Cells over several columns do not count. HTMX reads an inline `text-align` and the `align` attribute. If your stylesheet aligns cells by a class or a data attribute, pass a function that reads it to `HTMX.with_markdown_cell_align(f, align)` (public, not exported). It takes the cell and returns `:left`, `:center`, `:right` or `nothing`:

```julia
t = h.table(h.thead(h.tr(h.th("Model"), h.th("Time"))),
            h.tbody(h.tr(h.td("RK"), h.td("38.1"; class="number"))))
number(cell) = get(HTMX.attrs(cell), :class, "") == "number" ? :right : nothing
HTMX.with_markdown_cell_align(() -> repr("text/markdown", t), number)
# "| Model | Time |\n| --- | --: |\n| RK | 38.1 |\n\n"
```

Every block element starts on its own line: inline text before it inside a container (`h.div("lead", h.h2("x"))`) is closed as a paragraph, and content after a list item starts after a blank line.

A block container (`div`, `nav`, `dl`, …) is a paragraph boundary, as in HTML: `h.div(h.div("one"), h.div("two"))` renders `"one\n\ntwo"`, not `"onetwo"`. It adds no blank line at the end of the output. Inside content that must stay one paragraph — the text of a link or other inline element, a heading, a figure caption — containers stay transparent, so `h.a(h.div("card"), h.div("sub"))` is still one link. A paragraph there, where a blank line would end that content, is set off by a line break, written as a `<br>` is: `h.a(h.p("Title"), h.p("Subtitle"); href="/x")` renders `"[Title\\\nSubtitle](/x)"`, a heading gets a space instead and a table cell `<br>`.

HTMX uses a child's own `show(io, MIME"text/markdown"(), x)` when available.
Plain text and numbers join the running line as text. In a custom Markdown
method, use `print(io, text)` for raw text and delegate to `show` for nodes.
If the child's HTML is a block element, declare it so its siblings start a
new paragraph.

```julia
HTMX.markdown_block(::MyCard) = true   # delimited like a div
```

The blank line that follows a list item or block container goes in front of the first content that `show` writes, and line endings it opens with count toward that blank line, so splitting its output into several writes does not move the blank line into a later one: `print(io, "\n\n::: {.note data-name=\""); print(io, "x"); print(io, "\"}\nbody\n:::\n\n")` after a `div` keeps `data-name="x"` intact.

That `show` runs while the document is written, and a `Node` it prints renders inside the call, in the place it was printed: whatever the `show` holds while printing (a counter, a scoped value such as a heading level) applies to that node's own children. It normally runs once per occurrence. It runs a second time when its output holds the only in-page link to an element's id (the document is then written again, with that id), and once more inside a `header` or a `details`' label `summary`, whose layout is probed first, so it should have no side effects beyond its output. A `summary` of a `details` whose body writes nothing is not rendered at all.

To lay its content out as a block of its own, such a `show` writes a Pandoc div with `HTMX.markdown_div` (public, not exported). Its content is what the function passed first writes:

```julia
struct Note
    text::String
end
function Base.show(io::IO, m::MIME"text/markdown", x::Note)
    HTMX.markdown_div(io; class="note") do io
        show(io, m, h.p(x.text))
    end
end

repr("text/markdown", h.div("before", Note("text"), "after"))
```
```text
before

::: {.note}

text

:::

after
```

The div starts a paragraph of its own and closes `:::` on a line of its own, wherever the value sits: at top level, among a node's children, inside an `article` or a `figure`. Its attribute block holds an `id`, the space-separated `class` names and any other keyword as `key="value"` (`custom_style="Note"` writes `custom-style="Note"`; `nothing` and `false` leave it out); `lang` also sets the content's language. Where a fence would break the line (inside a link, emphasis or heading, a table cell or a list item) it is a span `[text]{.note}` instead, as HTMX writes an element's own `id` and `lang` there, with a paragraph in it set off by a line break (`"- [*Note:*\\\n  text]{.note}\n"` in a list item), and inside a `<pre>` body the content is written verbatim. `HTMX.markdown_block_context(io)` tells whether a block can start where the `show` writes, for a `show` that writes something else in a span. Neither needs HTMX's Markdown stream type: at top level `markdown_div` starts that stream itself, and a stream wrapped in an `IOContext` is used through the wrapper.

A foreign `show` may wrap its stream in an `IOContext` before printing nodes. Those nodes retain the active paragraph, list, language, table-cell and linked-id state. New properties override inherited ones for that render; subsequent siblings keep the original properties.

The output targets Pandoc and Quarto, so their documents keep what accessible (tagged) PDF output needs:

- An image's alt text is a Pandoc attribute, `![](src){alt="…"}`. A described image alone in its paragraph (`![alt](src)`) would be a Pandoc implicit figure, which Quarto captions with the description while dropping the image's alt text. GFM and Julia `Markdown` show the attribute as text.
- An element whose `lang` differs from the enclosing language is written in a Pandoc language scope: a block as a fenced div `::: {lang="en"}`, inline content (and a block inside a list item, table cell, heading or caption) as a span `[…]{lang="en"}`. The `html` element's `lang` is the document language and writes nothing; Quarto takes that from its own `lang:` option.
- List continuation lines are indented to the content column after the marker. Multiple paragraphs, hard line breaks and nested lists remain inside their item, including content printed by a foreign `show`.
- An `ol` is numbered from its `start`. A list directly after another list starts after a blank line, and two adjacent lists of the same kind are kept apart by a `<!-- -->` line.
- An element's `id` is written when an in-page link of the same document points at it (`h.a("T0"; href="#abschnitt-T0")`), so the link resolves when Quarto renders the Markdown (Typst stops on a link to a missing label). Ids nothing links to, such as hx-swap targets, are not written. A block element becomes a fenced div `::: {#id}`, which also carries a changed `lang` (`::: {#id lang="en"}`); a heading writes `## Title {#id}`, and a `section` or `article` puts its id on the heading that opens it (else it is a fenced div). Inline content, an image, a list item, a table cell, row or section, and a block inside a list item, table cell or inline content get an empty anchor span `[]{#id}` in front of them; two anchors in a row are kept apart by a zero-width space, since Typst keeps one label per position. An id outside letters, digits and `_ . : -` is written `{id="…"}`. The links are collected once per top-level `show`, from `<a href="#…">` in the tree, from strings, and from the Markdown of other children; a document assembled from several separate `show` calls does not share them. Quarto numbers a div whose id starts with `fig-`, `tbl-` or `lst-` as a figure, table or listing.

Conversion table:

| HTML tag                          | Markdown                  |
|-----------------------------------|---------------------------|
| `h1`–`h6`                         | `#` … `######` headings   |
| `p`                               | paragraph                 |
| `ul` + `li`                       | `- item` lines            |
| `ol` + `li`                       | `1. item` lines, numbered from `start` |
| `pre`                             | fenced code block         |
| `blockquote`                      | `> ` prefixed lines       |
| `table` + `thead`/`tbody`/`tr`    | pipe-style Markdown table with its columns' alignment; on the full column grid for a multi-row header or spans (a Pandoc grid table inside `HTMX.with_markdown_grid_tables(f, true)`) |
| `img`                             | `![](src){alt="…"}`, inline |
| `figure` + `figcaption`           | `::: {#id}` fenced div, caption last |
| `a`                               | `[text](href)`; without a target (no `href`, as on an htmx-only `h.a("x"; hx_get=…)`, or `href=""`/`"#"`) just its content, like a `span` |
| `br`                              | hard line break, a `\` ending the line (a bare newline would be a soft break, joined with a space); nothing where it ends a paragraph or block, a space in a heading, `<br>` in a table cell |
| `strong`/`b`, `em`/`i`            | `**…**`, `*…*`; blanks at either end go outside (`h.strong("Label: ")` is `**Label:** `), and an empty one is left out |
| `code`                            | `` `…` ``, with a longer delimiter when the text holds backticks |
| `article`, `section`              | wrapped in `---` dividers; inside `HTMX.with_markdown_seams(f, false)` written as a `div` is |
| `header`                          | `### ` when inline-only; its own blocks (heading, nav, …) unprefixed |
| any element with a linked `id`    | `::: {#id}` (block), `## T {#id}` (heading, section), `[]{#id}` anchor (other) |
| `title`                           | `# `                      |
| `hr`                              | `---`                     |
| `script`, `style`, `meta`, `link` | skipped                   |
| Block containers (`div`, `main`, `body`, `html`, `form`, `nav`, `footer`, `aside`, `address`, `fieldset`, `hgroup`, `dialog`, `dl`, `dt`, `dd`) | recurse as a paragraph boundary |
| `details` + `summary`             | a block container whose first `summary` is its label: a bold paragraph (`**Label**`), or the summary's own blocks such as a heading, then the whole body; a line break sets the label off in a list item, table cell or link; nothing at all when the body writes nothing |
| Other containers (`span`, `label`, `summary`, `head`) | recurse transparently (a `summary` after the first is body content) |

Unknown tags fall through transparently — their text content is printed.

Text of only spaces or tabs between elements is written mid-line, where it separates inline content (`h.p(h.strong("a"), " ", h.em("b"))` gives `**a** *b*`), and left out at the start of a line, where Markdown would read it as indentation: Pandoc opens no fenced div at ` ::: {.note}`, and four spaces start an indented code block. A `<pre>` body and a value's own `show` keep their blanks as written.

### Building HTML from Markdown

`md_to_node(s)` turns a Markdown string (or a parsed `Markdown.MD` AST) into an `h.*` tree, for embedding user-authored Markdown inside an HTMX page.

```julia
julia> md_to_node("**bold** and `code`")
```
```html
<div><p><strong>bold</strong> and <code>code</code></p></div>
```

```julia
import Markdown
md_to_node(Markdown.parse("""
# Title
- one
- two
"""))
```

Supported constructs:

- Paragraphs, headings (`#` … `######`), bold, italic, inline `code`
- Fenced and indented code blocks — `<pre><code>`, with the fence's language as `class="language-…"`
- Admonitions (`!!! note "Title"`) and footnotes, with the elements and classes of Markdown.jl's HTML
- Links, images
- Lists (ordered and unordered), blockquotes
- Tables preserve column alignment with `align`. Leading blanks stay separate, even in a fully blank row. For example, `| | | 2 |` has three cells. Blanks after a filled cell extend its `colspan`, so `| Detail |||` has one cell spanning three columns.
- Horizontal rules (`---`)
- LaTeX math — emitted as `$$…$$` strings, suitable for KaTeX/MathJax to pick up downstream

Since HTMX 1.4.8, `md_to_node` renders plain tables. To keep sortable headers
and pair each row with its first full-width detail row, use
`HTMXObjects.render_markdown(Markdown.parse(text))` with HTMXObjects 0.1.224
or later. Load `htmx` or `sortable_table_js` on the page. Parsing first keeps
Julia's Markdown dialect and its empty-cell spans.

## A small worked example

A "live counter" snippet using `h`, `auto`, and an OOB swap:

```julia
function counter_response(n::Int)
    main  = h.div(id="counter")(
        string(n),
        h.button(hx_post="/inc", hx_target="#counter")("+"),
    )
    mirror = h.span(string(n)) => "counter-mirror"   # OOB-swapped mirror elsewhere
    auto([main, mirror]; wrap=string)
end
```

A tiny page with a Hyperscript-driven menu toggle:

```julia
page = h.html(
    h.head(h.title("Demo"),
           h.script(src="https://unpkg.com/htmx.org")),
    h.body(
        h.button(_"on click toggle .open on #menu")("Menu"),
        h.nav(id="menu", class="closed")(
            h.a(href="/")("Home"),
            h.a(href="/about")("About"),
        ),
    ),
)
```

## See also

- [API Reference](api.md) — auto-generated from docstrings
- [HTMXObjects.jl](https://github.com/nsiccha/HTMXObjects.jl) — Oxygen + HTMX app scaffolding built on top of HTMX.jl
- [HTMX](https://htmx.org/) — the HTMX project
- [Hyperscript](https://hyperscript.org/) — the `_` attribute scripting language
