# HTML entity escaping for `&`, `"`, `'`, `<`, `>`.
const _ESCAPE_PAIRS = ('&' => "&amp;", '"' => "&quot;", '\'' => "&#39;", '<' => "&lt;", '>' => "&gt;")
escape(x::AbstractString) = replace(x, _ESCAPE_PAIRS...)
_escape(io::IO, x::AbstractString, pairs) = replace(io, x, pairs...)
_html_escape(io::IO, x::AbstractString) = _escape(io, x, _ESCAPE_PAIRS)
_show_text(io, ::MIME"text/html", x::AbstractString) = _html_escape(io, x)

const _CHARACTER_REFERENCE = r"&(?:#[0-9]+|#[xX][0-9A-Fa-f]+|[A-Za-z]+);"
const _NAMED_REFERENCES = Dict("amp" => "&", "lt" => "<", "gt" => ">", "quot" => "\"",
    "apos" => "'", "nbsp" => "\u00a0", "ndash" => "\u2013", "mdash" => "\u2014", "minus" => "\u2212")

"""
    HTMX.unescape(s) -> String

Replace the character references in `s` with the characters they stand for: the
text that a rendered text child or attribute value was written from. It reads
numeric references (`&#39;`, `&#x27;`) and the names `amp`, `lt`, `gt`, `quot`,
`apos`, `nbsp`, `ndash`, `mdash` and `minus`. Any other name, a number that is
no character and a reference without its `;` stay as they are.

Each reference is read once, so `&amp;lt;` becomes `&lt;`. Tags are not removed.
The result is plain text: pass it to [`h`](@ref) as it is, never in [`Raw`](@ref).

```julia-repl
julia> HTMX.unescape("/plot?a=1&amp;b=&quot;x&quot;")
"/plot?a=1&b=\\"x\\""
```
"""
unescape(s::AbstractString) = replace(s, _CHARACTER_REFERENCE => _referenced_text)

function _referenced_text(ref::AbstractString)
    name = SubString(ref, 2, lastindex(ref) - 1)  # ASCII, between `&` and `;`
    startswith(name, '#') || return get(_NAMED_REFERENCES, name, ref)
    hex = startswith(name, r"#[xX]")
    code = tryparse(UInt32, SubString(name, hex ? 3 : 2); base=hex ? 16 : 10)
    code === nothing || !isvalid(Char, code) ? ref : string(Char(code))
end

function Base.show(io::IO, m::MIME"text/html", n::Node)
    a, kids = attrs(n), children(n)
    # A rebuilt node can retain a collection. Its scripts belong in the
    # opening tag, so expand it once before writing either part of the node.
    # The usual, already flat children stay in their original vector.
    if any(c -> !(c isa Union{Node,String}) && _by_element(m, c), kids)
        flat = Any[]
        has_script = _fold_children(_html_collect!, flat, m, kids, false)
        kids = flat
    else
        has_script = any(c -> c isa HyperscriptString, kids)
    end
    print(io, '<', tag(n))
    for (k, v) in a
        # A normalized `_` attribute is moved to the end, unless the exact-
        # parts constructor supplied an existing `_` slot to replace.
        k === :(-) && continue
        if k === :(_)
            _html_hyperscript(io, n, kids, has_script)
            continue
        end
        # Omit string-valued "false" ONLY for true boolean attributes; for
        # enumerated/ARIA attributes "false" is meaningful and must render.
        (_given(v) === nothing || v == "false" && k in _BOOLEAN_ATTRS) && continue
        print(io, ' ', k, '=', '"')
        _html_escape(io, string(v))
        print(io, '"')
    end
    !haskey(a, :_) && (haskey(a, :-) || has_script) &&
        _html_hyperscript(io, n, kids, has_script)
    print(io, '>')
    for child in kids
        _show_child(io, m, child)
    end
    tag(n) in VOID_ELEMENTS || print(io, "</", tag(n), '>')
end

function _html_collect!(out, m, c, has_script)
    push!(out, c)
    has_script || c isa HyperscriptString
end

# Each fragment goes straight to the destination, so concatenation is linear
# and rendering never mutates the node's attributes or children.
function _html_hyperscript(io, n, kids, has_script)
    script = _attr(n, :-)
    script === nothing && (script = _attr(n, :_))
    script === nothing && !has_script && return
    print(io, " _=\"")
    script === nothing || _html_escape(io, string(script))
    if has_script
        for c in kids
            c isa HyperscriptString || continue
            print(io, '\n')
            _html_escape(io, c)
        end
    end
    print(io, '"')
end
