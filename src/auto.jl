"""
    auto(x; wrap)

Convert `x` to an HTML string, applying `wrap` to the result. `wrap` is
mandatory — pass `wrap=string` (or `wrap=identity`) when calling directly;
web frameworks built on top of HTMX.jl typically inject their own wrapper.

- `AbstractString` — passed through to `wrap`
- `AbstractArray` — elements are recursively `auto`'d and joined with newlines
- `Pair(content, id)` — wrapped in an OOB-swap `div` with `hx-swap-oob="true"`
  (table elements like `<tr>` are additionally wrapped in `<template>` so HTMX
  can swap them past the browser's `innerHTML` parser). Only the value itself and
  the elements of an array are swapped: as a child of a [`Node`](@ref), the pair
  is the same element in its place, without `hx-swap-oob`
- Anything else — rendered via `repr("text/html", x)`
"""
auto(x; wrap) = wrap(repr("text/html", x))
auto(x::AbstractString; wrap) = wrap(x)
function auto(xs::AbstractArray; wrap)
    io = IOBuffer()
    first = true
    for x in xs
        first || print(io, '\n')
        _auto_write(io, x)
        first = false
    end
    wrap(String(take!(io)))
end
# Any value goes through `auto`, which other types may extend. Nodes, most of a
# response, write straight into it.
_auto_write(io, x) = print(io, auto(x; wrap=identity))
_auto_write(io, x::Node) = show(io, MIME"text/html"(), x)

# Table elements (tr, td, th, thead, tbody, tfoot) are silently stripped by
# the browser's innerHTML parser when they lack proper parent context.
# Wrapping in <template> lets HTMX swap them correctly.
const _table_tags = Set([:tr, :td, :th, :thead, :tbody, :tfoot, :caption, :colgroup, :col])
_make_oob(content, id) = _with_id(content, id)(; hx_swap_oob="true")
# Wrap an OOB swap in a <template> when the content is a table sub-element.
# Dispatched on Node vs anything else; non-Node content always passes through.
_template_if_table(content::Node, oob) =
    tag(content) in _table_tags ? h.template(oob) : oob
_template_if_table(_, oob) = oob
function auto((content, id)::Pair; wrap)
    oob = _template_if_table(content, _make_oob(content, id))
    auto(oob; wrap)
end
