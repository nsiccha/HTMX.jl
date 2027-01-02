# Changelog

## 1.4.17

- A node rebuilt with `Node(tag, attrs, children)` renders as the built one in
  Markdown and Hyperview XML wherever its children hold a collection or a
  `content => id` pair. Markdown left out such table rows and cells, lost the
  language of a code block and wrote a `<details>` label as plain text.
- A matrix directly inside a `<figure>` writes each element as a block of its own
  in Markdown, as a vector there does.

## 1.4.16

- HTML keeps hyperscript inside nested collections when rendering a rebuilt
  node. It omits a `_` attribute set to `nothing` or `false`.
- Markdown puts whitespace outside emphasis marks even when it comes from
  nested children. Empty emphasis writes no marks. Inline code uses a delimiter
  longer than any run of backticks, including runs split across children.

## 1.4.15

- A pair `content => id` among a node's children renders as the content with that
  `id`, in HTML, Markdown and Hyperview XML. It was written as the `repr` of Julia
  objects. It gets no `hx-swap-oob`: only `auto`, given the pair or an array that
  holds it, swaps out of band. A pair of plain values (`h.td("a" => 1)`) is still
  its text.

## 1.4.14

- Add `HTMX.unescape(s)` (public, not exported), which decodes the character
  references in HTML text or an attribute value: numeric ones and the names
  `amp`, `lt`, `gt`, `quot`, `apos`, `nbsp`, `ndash`, `mdash` and `minus`.

## 1.4.13

- Markdown tables mark the alignment of their columns: `--:` right, `:-:`
  centered, `:--` left, in pipe tables and in the header rule of Pandoc grid
  tables. A column takes the alignment all its body cells have (an inline
  `text-align`, else `align`), or its header's when they state none. Tables
  that state no alignment are written as before. A table from `md_to_node`
  states one for every column, so its Markdown now has marks.
- Add `HTMX.with_markdown_cell_align(f, align)` (public, not exported), which
  reads a cell's alignment with your function, for a stylesheet that aligns
  cells by a class or a data attribute.

## 1.4.12

- `md_to_node` keeps a fence's language as `class="language-…"` on its `code`.
  Pages that highlight such code now highlight these blocks too.
- `md_to_node` converts admonitions and footnotes to the elements and classes
  of Markdown.jl's HTML. They were written as the `repr` of Julia objects.
- Markdown puts the blanks at the ends of `strong` and `em` outside the marks:
  `h.strong("Label: ")` is `**Label:** `, where `**Label: **` showed its
  asterisks. An empty element writes nothing.
- Markdown code spans can hold backticks, and blanks or unpaired parentheses
  in link and image URLs are percent-encoded. In a `pre`, `strong`, `em` and
  `code` write only their content.
- `_"…"` literals accept quotes: `_"put \"hi\" into me"`.
- Hyperview XML writes one behavior per `hx-trigger` event, translates
  `delay:`, `revealed` and `intersect`, reads `hx-swap` with modifiers and
  `hx-push-url="false"`, and keeps `checked` and `selected`. The `value` of a
  checkbox or radio button is no longer passed on: a `<switch>`'s `value` is
  its state.
- A node rebuilt with `Node(tag, attrs, children)` renders nested collections,
  `nothing` children and `nothing` or `false` attributes as a built node does,
  in every format. Hyperscript children no longer appear as text in Markdown.
- Markdown and Hyperview XML respect `Base.showable` for a child, as HTML does.

## 1.4.11

- **Breaking behavior change** — HTMX no longer advertises Hyperview XML
  display for arbitrary Julia values. Numeric arrays such as `[1.25, 2.5]`
  previously rendered as `1.252.5`. Render a `Node` or an array with element
  type `Node` directly. Wrap mixed siblings in `h.div(xs)` and inline text in
  `h.span(text)` to retain XML escaping. Custom HXML methods still take
  precedence over child fallback rendering.

## 1.4.10

- **Breaking behavior change** — HTMX now provides Markdown display only
  for `Node` and `AbstractArray{Node}`. Loading HTMX no longer makes a
  documentation builder display `[1.25, 2.5]` as `1.252.5`. Wrap mixed
  siblings in `h.div(xs)` before rendering. In custom Markdown methods,
  use `print(io, text)` for raw text and `show(io, m, node)` for nodes.

## 1.4.9

- `md_to_node` now keeps each leading blank table cell and its column
  alignment, including in entirely blank rows. Previously, two or more
  leading blanks merged into one spanning cell. Blanks after a filled
  cell still extend its span.

## 1.4.8

- **Breaking behavior change** — `md_to_node` now builds plain tables.
  It no longer adds sort handlers, pointer and sortable-table classes, or
  paired row IDs. Column alignment, empty-cell spans and every row are
  preserved. For interactive tables in Julia's Markdown dialect, use
  `HTMXObjects.render_markdown(Markdown.parse(text))` with HTMXObjects
  0.1.224 or later and load `htmx` or `sortable_table_js` on the page.

## 1.4.7

- `md_to_node` distinguishes inline code from code blocks by their enclosing
  Markdown container, rather than by the presence of a language label.
  Unlabelled fenced and indented blocks now retain `pre > code` structure
  and whitespace; code inside paragraphs, formatting, headings, links and
  table cells stays inline. A standalone `Markdown.Code` is a block, matching
  Markdown.jl's HTML renderer; wrap it in `Markdown.Paragraph` for inline use.

## 1.4.6

- Markdown nodes printed through an `IOContext` retain the active document's
  paragraph boundaries, list and table context, and inherited IO properties.
  Newer context properties override older ones without escaping their scope.
- Markdown list continuations are indented to the item's content column.
  Multiple paragraphs, nested lists and hard line breaks stay inside their
  item, including content written by a foreign `show` method. Items that
  already end on a new line no longer add a redundant trailing line break.
- Refresh the app's maintained source pins and the documentation runtime,
  including the published PrecompileTools repair for Julia 1.10. Migrate
  documentation to the current VitePress template, repair section links,
  and preserve standalone search and version metadata.
- Update CI actions and the Julia test matrix; prepare Dependabot coverage
  for Julia, npm and Actions on `dev`, replacing CompatHelper.
- Fix the hyperscript gallery example to pass snippets as children,
  restoring the gallery and the example's route.
- Build gallery cards with the shared metadata helper so search and
  pagination recognize the custom cards.

## 1.4.5

- Support OrderedCollections 2 alongside major 1, allowing consumers to resolve
  current releases while preserving Julia 1.10 support.

## 1.4.4

- `md_to_node` converts Markdown images to image nodes with their source and
  alternate text, instead of printing the Julia AST representation. Ordered
  lists retain a non-default starting number, including zero; default lists
  keep their existing HTML spelling.
- HXML behavior nodes escape `trigger`, `verb` and `delay` with the same XML
  attribute writer as `action`, `href` and `target`. Quotes and other XML
  metacharacters in these values no longer corrupt the emitted markup.
- HXML places `iframe`, `embed` and `object` projections directly in their
  enclosing view. Their `web-view` elements no longer sit inside anonymous
  text runs, so surrounding text remains separate from the embedded content.

## 1.4.3

- A tuple, a vector inside the children or a generator holds children: the
  builder (`h.tag(...)`, `Node(tag, args...)`) and the call syntax
  (`node(args...)`) splice its elements in order, at any depth, and drop a
  `nothing` wherever it sits. Before, only a vector argument was spliced, and
  anything else was one child that HTML, Markdown and HXML all wrote as its
  Julia `repr`: `h.dl([(h.dt(k), h.dd(v)) for (k, v) in pairs]...)` showed
  `(HTMX.Node(:dt, …), HTMX.Node(:dd, …))` as text instead of a definition
  list. That call, the same vector passed without `...`, a tuple argument
  `h.p(("x", h.br(), h.small("y")))`, nested vectors and
  `h.ul(h.li(x) for x in xs)` now give the nodes. A vector whose elements are
  each one child (`Vector{Node}`, `Vector{String}`) still appends as it is.
  The exact-parts constructor `Node(tag, attrs, children)` keeps its children
  as given.

## 1.4.2

- In Markdown, text of only spaces or tabs between elements no longer indents
  the line after it. Before, such text at the start of a line was written as
  it was, so the block after it was indented: Pandoc did not open a fenced div
  written as ` ::: {.note}` and printed it as text (and its closing `:::`
  closed the enclosing div instead), and four spaces turned the next paragraph
  into an indented code block or the next list item into a nested list.
  `h.div(h.p("Prose."), " ", h.h2("Heading"))` now gives
  `"Prose.\n\n## Heading\n"`, and `h.ul(h.li("a"), " ", h.li("b"))` gives
  `"- a\n- b\n"`. Mid-line such text is still written, as the separator
  between inline content (`h.p(h.strong("a"), " ", h.em("b"))` gives
  `"**a** *b*"`), and so is a leading blank in a span's content. A `<pre>` body
  and a value's own `show` keep their blanks as written, since those are
  Markdown (Julia's `Markdown` writes a list item's continuation indent as text
  of its own).

## 1.4.1

- In Markdown, a `<details>` keeps its `<summary>`. Before, the summary was
  dropped as a toggle label, so a disclosure's label (a table's title, a
  card's question) was missing from every Markdown read. Markdown has no
  viewport to collapse into, so a `<details>` now writes its first
  `<summary>` as a bold paragraph, `**Label**`, followed by its whole body,
  the way HTMXObjects' `SemanticDisclosure` writes its label. A summary
  holding a heading or other blocks writes them as they are; in a list item,
  a table cell or a link a line break sets the label off instead of a blank
  line. A `<details>` whose body writes nothing (nothing, a button, a form of
  controls only) still writes nothing, its label included. A later
  `<summary>` is body content, as in HTML. A value's `show` inside the label
  `<summary>` runs once more for its layout probe, as inside a `<header>`.

## 1.4.0

- In Markdown, a table that a pipe table cannot hold (a header of several
  rows, a `colspan` or `rowspan` above 1, a row wider than the header) keeps
  every cell in its column. Before, the first row was written as the header,
  spans were ignored and later header rows became body rows, so Pandoc
  dropped cells past the first row's width and a span moved the cells after
  it one column over, with no error. The table is now laid out on its full
  column grid and written as one pipe table: each column's header joins the
  header cells over it, top to bottom, with `" / "` (`Group A / Column 1`),
  and the positions a body cell spans are empty cells, which `md_to_node`
  reads back as a colspan. `<thead>` rows head the table wherever the section
  sits. A table a pipe table holds is written as before.
- Add `HTMX.with_markdown_grid_tables(f, on::Bool)` and
  `HTMX.markdown_grid_tables()` (public, not exported). Inside
  `with_markdown_grid_tables(f, true)` such a table is a Pandoc grid table
  instead, with every header row and span as in the HTML, for Markdown that
  Pandoc (so Quarto, for a PDF) reads; GFM and Julia's `Markdown` show a grid
  table as text. A grid cell that opens like a block (`-`, `1.`, `#`, `>`, …)
  gets that marker escaped. The setting is a scoped value, like
  `with_markdown_seams`; the default is off.

## 1.3.1

- In Markdown, the blank line that follows a list item or block container is
  written in front of the first write that holds content, and the line
  endings that write opens with count toward it. A value's `show` that opened
  a block with its own line endings and printed the rest in further writes
  got that blank line inside its second write:
  `print(io, "\n\n::: {.note data-name=\""); print(io, "cs-trend"); …` right
  after a `div` wrote `data-name="\n\ncs-trend"`. It now gets what one write
  of the same bytes gets. Text that opens with a single line ending right
  after a container now starts a new paragraph as well:
  `h.div(h.div("one"), "\ntwo")` renders `"one\n\ntwo"`, where it rendered
  `"one\ntwo"`, one paragraph.

## 1.3.0

- Add `HTMX.with_markdown_seams(f, on::Bool)` and `HTMX.markdown_seams()`
  (public, not exported). Inside `with_markdown_seams(f, false)` Markdown
  writes every `<article>` and `<section>` as a `<div>` is, without the
  leading `---` seam, which Pandoc reads as a horizontal rule in a PDF. A
  linked `id` still goes on the opening heading or a fenced div, a `lang`
  still becomes a fenced div, and an `<hr>` still writes `---`. The setting
  is a scoped value: every Markdown render inside `f` sees it, fresh renders
  in a value's own `show` and spawned tasks included, and a nested
  `with_markdown_seams(g, true)` switches the seam back on. The default is
  on, so output without the switch is unchanged.
- Depend on ScopedValues.jl (1.6), which uses `Base.ScopedValues` on Julia
  1.11 and newer.

## 1.2.1

- In Markdown, a `<p>` inside content that must stay one paragraph (a link or
  other inline element, a heading, a figure caption, the span
  `HTMX.markdown_div` writes in a list item, link, heading or table cell, an
  element's own `lang` span) is set off by a line break, written as a `<br>`
  is there: a hard break `\` + newline, a space in a heading, `<br>` in a
  table cell. It wrote a blank line, which ended the span, link, heading or
  caption around it: `- [*lbl*\n\nSECRET]{.x}` is now
  `- [*lbl*\` + newline + `SECRET]{.x}`.

## 1.2.0

- Add `HTMX.markdown_div` and `HTMX.markdown_block_context` (public, not
  exported) for a non-Node value's Markdown `show`: write a Pandoc div
  `::: {#id .class key="value"}` around content that starts a paragraph of its
  own, or a span where a fence would break the line (a table cell, a list
  item, inline content), and tell which applies, without HTMX's internal
  Markdown stream. `markdown_block`, `markdown_div` and
  `markdown_block_context` are declared `public` on Julia 1.11 and newer.
- Reuse buffers when converting node arrays to HTML, retaining custom `auto`
  dispatch for foreign values and nested arrays.
- Avoid rendering empty Markdown table anchor prefixes and stream HXML class
  tokens without intermediate vectors.
- Render a non-Node value's Markdown `show` while the document is written
  again, so the nodes it prints render inside that call: state it holds while
  printing applies to them, and a `show` that wraps itself in a node when not
  handed HTMX's stream no longer overflows the stack. It runs once per
  occurrence; a second render happens only when its output holds the only link
  to an element id. Header layout probes no longer use an exception.

## 1.1.1

- Require Julia 1.10 or newer for streaming string replacement.
- Stream HTML and HXML escaping without copying nodes or building escaped
  attribute strings; aggregate hyperscript fragments in linear time.
- Share attribute normalization and pass Markdown AST child vectors directly
  to constructors.
- Stop Markdown header layout probes at the first block and reuse foreign
  renderer output within a render, preserving context-dependent output.
- Precompile representative construction, serialization, and Markdown parsing
  paths. Organize the implementation by renderer and conversion stage.

## 1.1.0

- Add the `HTMX.markdown_block` trait for foreign Markdown children.
