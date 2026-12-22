# --- Markdown AST → h.* Node conversion ---

"""
    md_to_node(md)

Convert a markdown string or `Markdown.jl` AST into `h.*` HTML nodes.

Leading empty cells keep their own alignment. After the first filled cell,
each empty cell extends the preceding filled cell's span. Each body row is
independent, including rows that span the full width of the table.

Code in inline containers becomes `code`; block code becomes `pre > code`,
including unlabelled fenced and indented blocks. A fenced block's language is
the class `language-…` of its `code`, which the Markdown renderer reads back. A
standalone `Markdown.Code` is treated as a block, as in Markdown.jl's HTML
renderer.

Admonitions and footnotes have the structure and classes that Markdown.jl's
HTML renderer gives them (`div.admonition`, `div.footnote`, `a.footnote`).

Inline math uses MathJax's `\\(...\\)` delimiters; display math (including
fenced `math` blocks and standalone `Markdown.LaTeX` nodes) uses double-dollar
delimiters. Formula text is HTML-escaped like other ordinary node children.

# Example
```julia
md_to_node("**bold** and `code`")
md_to_node(Markdown.parse("**bold** and `code`"))
# both => h.div(h.p(h.strong("bold"), " and ", h.code("code")))
```
"""
md_to_node(s::AbstractString) = _md_to_node(Markdown.parse(s))
md_to_node(x) = _md_to_node(x)

# Internal recursive converter — handles Markdown AST nodes and string leaves
# Code and LaTeX carry no inline/block flag, so their enclosing containers
# select inline conversion while document/list/blockquote blocks keep display.
_md_inline_to_node(x) = _md_to_node(x)
_md_inline_to_node(c::Markdown.Code) = h.code(c.code)
_md_inline_to_node(l::Markdown.LaTeX) = "\\($(l.formula)\\)"

_md_to_node(s::AbstractString) = s
_md_to_node(md::Markdown.MD) = h.div(_md_to_node.(md.content))
_md_to_node(p::Markdown.Paragraph) = h.p(_md_inline_to_node.(p.content))
_md_to_node(b::Markdown.Bold) = h.strong(_md_inline_to_node.(b.text))
_md_to_node(i::Markdown.Italic) = h.em(_md_inline_to_node.(i.text))
function _md_to_node(c::Markdown.Code)
    # the first word: a Documenter fence such as `jldoctest; output = false`
    # goes on with options
    lang = match(r"[^\s;]*", c.language).match
    h.pre(h.code(c.code; class=isempty(lang) ? nothing : "language-$lang"))
end
_md_to_node(l::Markdown.Link) = h.a(_md_inline_to_node.(l.text); href=l.url)
_md_to_node(i::Markdown.Image) = h.img(; src=i.url, alt=i.alt)
_md_to_node(::Markdown.LineBreak) = h.br()
_md_to_node(hdr::Markdown.Header{level}) where {level} = h("h$level", _md_inline_to_node.(hdr.text))
_md_to_node(bq::Markdown.BlockQuote) = h.blockquote(_md_to_node.(bq.content))
_md_to_node(a::Markdown.Admonition) = h.div(; class="admonition $(a.category)")(
    h.p(a.title; class="admonition-title"), _md_to_node.(a.content))
# A reference to a footnote, or, with a text, the footnote.
_md_to_node(f::Markdown.Footnote) = isnothing(f.text) ?
    h.a("[$(f.id)]"; href="#footnote-$(f.id)", class="footnote") :
    h.div(; class="footnote", id="footnote-$(f.id)")(
        h.p(f.id; class="footnote-title"), _md_to_node.(f.text))
_md_to_node(list::Markdown.List) = begin
    items = [_li_for(item) for item in list.items]
    list.ordered == -1 && return h.ul(items)
    # Keep the default HTML spelling, but retain an explicit non-default start.
    h.ol(items; start=list.ordered == 1 ? nothing : list.ordered)
end
_li_for(item) = begin
    info = _task_list_marker(item)
    info === nothing && return h.li(_md_to_node.(item))
    (checked, first_inline, rest_blocks) = info
    h.li(h.input(; type="checkbox", disabled=true,
                   checked = checked ? true : nothing),
         " ",
         _md_inline_to_node.(first_inline),
         _md_to_node.(rest_blocks))
end
# GFM task-list detection: a list item whose first inline leaf starts with
# `[ ]`, `[x]`, or `[X]` (optionally followed by a space) renders as a
# disabled checkbox + the rest. Returns `(checked, first_inline_content,
# rest_blocks)` so the caller can splice the first paragraph's inlines
# directly beside the checkbox (no wrapping `<p>` that would force a line
# break) and render any trailing blocks normally.
_task_list_marker(item) = begin
    isempty(item) && return nothing
    first_block = item[1]
    first_block isa Markdown.Paragraph || return nothing
    content = first_block.content
    isempty(content) && return nothing
    leaf = content[1]
    leaf isa AbstractString || return nothing
    m = match(r"^\[([ xX])\][ \t]*(.*)$"s, leaf)
    m === nothing && return nothing
    checked = m.captures[1] != " "
    rest = String(m.captures[2])
    first_inline = isempty(rest) ? content[2:end] : vcat(Any[rest], content[2:end])
    (checked, first_inline, item[2:end])
end
_md_to_node(::Markdown.HorizontalRule) = h.hr()
_md_to_node(t::Markdown.Table) = begin
    align_attr(a::Symbol) = a === :l ? "left" :
                            a === :c ? "center" :
                            a === :r ? "right" : nothing
    # MultiMarkdown colspan convention: an empty cell extends the preceding
    # non-empty cell rightward. `| A | B || D |` → B gets colspan=2 and the
    # empty cell is dropped. Leading empties (no preceding non-empty) stay
    # as plain empty cells.
    function collapse_empties(row)
        out = Tuple{Any, Int, Int}[]  # (content, colspan, first_col_idx)
        for (i, c) in enumerate(row)
            if isempty(c) && !isempty(out) && !isempty(first(out[end]))
                (content, span, idx) = out[end]
                out[end] = (content, span + 1, idx)
            else
                push!(out, (c, 1, i))
            end
        end
        out
    end
    function table_row(cell, row)
        h.tr([cell(_md_inline_to_node.(content);
                   align=align_attr(get(t.align, idx, :l)),
                   colspan=span > 1 ? span : nothing)
              for (content, span, idx) in collapse_empties(row)])
    end
    header, body = t.rows[1], @view t.rows[2:end]
    h.table(h.thead(table_row(h.th, header)),
            h.tbody([table_row(h.td, row) for row in body]))
end
_md_to_node(l::Markdown.LaTeX) = "\$\$$(l.formula)\$\$"
_md_to_node(x) = string(x)
