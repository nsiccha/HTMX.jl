"""
    HyperscriptString(s::AbstractString)

A string subtype that, when passed as a child to a [`Node`](@ref), is moved to the
`_` (hyperscript) HTML attribute instead of appearing as text content.

Multiple `HyperscriptString` children are concatenated with newlines in the `_` attribute.
Concatenation via `*` preserves the `HyperscriptString` type.

See also [`@__str`](@ref) for a literal constructor.
"""
struct HyperscriptString <: AbstractString
    data::String
end

# Normalize anything coming in
HyperscriptString(s::AbstractString) = HyperscriptString(String(s))

# Mandatory AbstractString interface — all delegated
Base.codeunit(s::HyperscriptString)                = UInt8
Base.ncodeunits(s::HyperscriptString)              = ncodeunits(s.data)
Base.codeunit(s::HyperscriptString, i::Integer)    = codeunit(s.data, i)
Base.isvalid(s::HyperscriptString, i::Integer)     = isvalid(s.data, i)
Base.iterate(s::HyperscriptString)                 = iterate(s.data)
Base.iterate(s::HyperscriptString, i::Integer)     = iterate(s.data, i)

Base.show(io::IO, s::HyperscriptString)  = show(io, s.data)
Base.print(io::IO, s::HyperscriptString) = print(io, s.data)
Base.String(s::HyperscriptString)        = s.data

Base.promote_rule(::Type{HyperscriptString}, ::Type{<:AbstractString}) = HyperscriptString
Base.convert(::Type{HyperscriptString}, s::AbstractString) = HyperscriptString(String(s))
Base.:*(a::HyperscriptString, b::HyperscriptString) = HyperscriptString(a.data * b.data)
"""
    @__str "text"

Create a [`HyperscriptString`](@ref) literal. Equivalent to
`HyperscriptString("text")`: `\$name` and `\$(expression)` interpolate, and `\\\$`
is a dollar sign. Quotes are written as in any string macro, `_"put \\"hi\\" into me"`
or `_\"\"\"put "hi" into me\"\"\"`.
"""
macro __str(ex)
    :($HyperscriptString($(esc(Meta.parse(_string_source(ex))))))
end
# The source of an ordinary string literal with the content `ex`: quotes are
# escaped, except in an interpolated `$(…)`, which is code.
function _string_source(ex)
    io = IOBuffer()
    print(io, '"')
    i = firstindex(ex)
    while i <= lastindex(ex)
        stop = nextind(ex, i)
        if ex[i] == '\\' && stop <= lastindex(ex) && ex[stop] != '"'
            stop = nextind(ex, stop)
        elseif ex[i] == '\\' || ex[i] == '"'
            # before a quote, a string macro's backslash is itself
            print(io, '\\')
        elseif ex[i] == '$' && stop <= lastindex(ex) && ex[stop] == '('
            stop = last(Meta.parse(ex, stop; greedy=false))
        end
        print(io, SubString(ex, i, prevind(ex, stop)))
        i = stop
    end
    print(io, '"')
    String(take!(io))
end
# A value that holds children instead of being one: a vector, a tuple
# (`(h.dt(term), h.dd(text))`, a cell's `(text, h.br(), note)`) or a generator
# (`h.li(x) for x in xs`). Its elements are spliced in order, at any depth, so
# a vector of `(dt, dd)` pairs gives `dt, dd, dt, dd`. No serializer has a
# meaning for such a value as one child: written with `string`, it was the
# Julia `repr` of its nodes.
const _Spliced = Union{AbstractVector,Tuple,Base.Generator}
# `c isa _Spliced`, tested one kind at a time: a test against the whole union
# costs about three times as much, the abstract `AbstractVector` most of it.
_holds_children(c) = c isa Tuple || c isa Base.Generator || c isa AbstractVector

# Whether each element of a vector with element type `T` is exactly one
# child, so the vector appends as it is (`Vector{Node}`, `Vector{String}`).
# Both tests fold to a constant for a known `T`.
_one_child_each(::Type{T}) where {T} = isconcretetype(T) && !(T <: Union{Nothing,Pair,_Spliced})

function _push_flat!(out, a::AbstractVector)
    _one_child_each(eltype(a)) && return append!(out, a)
    if eltype(a) <: _Spliced  # every element holds children: `[(dt, dd), …]`
        for x in a
            _push_flat!(out, x)
        end
        return out
    end
    start = length(out)
    append!(out, a)
    # Close the gaps that `nothing` elements leave in the appended tail, in
    # place (`out` is `_flatten`'s own fresh buffer). At the first element
    # that holds children, drop the tail not yet read and splice the rest of
    # `a` element by element, which keeps the whole walk linear. The test
    # against the abstract `AbstractVector` costs more than the rest of this
    # loop, so it runs only for a type not met yet: an element of the same
    # type as a node, a string or the last element tested is one child.
    n = start
    leaf = Node
    for i in start+1:length(out)
        c = out[i]
        c === nothing && continue
        T = typeof(c)
        if !(T === leaf || T === Node || T === String)
            if _holds_children(c)
                resize!(out, n)
                for x in view(a, firstindex(a) + (i - start - 1):lastindex(a))
                    _push_flat!(out, x)
                end
                return out
            end
            c isa Pair ? (c = _pair_child(c)) : (leaf = T)
        end
        out[n += 1] = c
    end
    resize!(out, n)
end
# A tuple child of any length or mix: one compiled method, as for `_flatten`.
function _push_flat!(out, @nospecialize(t::Tuple))
    for i in 1:nfields(t)
        _push_flat!(out, getfield(t, i))
    end
    out
end
function _push_flat!(out, g::Base.Generator)
    for x in g
        _push_flat!(out, x)
    end
    out
end
_push_flat!(out, a) = push!(out, a)
_push_flat!(out, p::Pair) = push!(out, _pair_child(p))
_push_flat!(out, ::Nothing) = out
# Flatten positional children in linear time: a vector, tuple or generator
# argument splices its elements in order, at any depth, and anything else
# becomes one child. (Folding `vcat` across the arguments instead is quadratic
# in the child count.) A `nothing` child, or a `nothing` element of a
# collection, is no child at all, as a `nothing` attribute is no attribute:
# `cond ? h.p("x") : nothing` leaves the paragraph out instead of writing the
# text "nothing".
#
# `args` is the caller's positional tuple, a new type for every child count and
# mix (`NTuple{83,Node}`, `Tuple{String,Node,String}`). The vararg builders
# reach `_flatten` through a dynamic call, and specializing on the tuple
# compiled one method instance per shape in every fresh process. Unspecialized,
# one compiled instance serves every tuple that arrives that way, and
# `_push_flat!` still specializes per child type, of which a page has a
# handful. A call site that knows its tuple type still infers (and may inline)
# it; `Base.@nospecializeinfer` would stop that and costs allocations on the
# splatting paths. `nfields` and `getfield` read the untyped tuple without a
# dispatch; `for a in args` would dispatch `iterate` and box its state on
# every child.
function _flatten(@nospecialize(args))
    out = Any[]
    for i in 1:nfields(args)
        _push_flat!(out, getfield(args, i))
    end
    out
end

# An attribute set to `nothing` or `false` is not there.
_given(v) = v === false ? nothing : v

function _attributes!(out, kwargs)
    for (k, v) in kwargs
        _given(v) === nothing || (out[_attr_symbol(k)] = v === true ? "true" : string(v))
    end
    out
end

# True HTML boolean attributes: presence alone = true, so any value (incl.
# "false") renders the attribute as set. For these, a string "false" must be
# omitted — `selected="false"` would otherwise still select the option. This is
# scoped to genuine boolean attributes ONLY; enumerated/ARIA attributes like
# aria-expanded="false" are meaningful and must still render (see show loop).
const _BOOLEAN_ATTRS = Set{Symbol}((
    :allowfullscreen, :async, :autofocus, :autoplay, :checked, :controls,
    :default, :defer, :disabled, :formnovalidate, :hidden, :inert, :ismap,
    :itemscope, :loop, :multiple, :muted, :nomodule, :novalidate, :open,
    :playsinline, :readonly, :required, :reversed, :selected,
))

# ============================================================================
# Node — the owned HTML node primitive
# ----------------------------------------------------------------------------
# Formerly a thin wrapper around `Cobweb.Node`; HTMX.jl now owns the ~40-line
# primitive directly (one type, no wrapper layer). A `Node` is plain data —
# `tag::Symbol`, `attrs::OrderedDict`, `children::Vector` — which makes both the
# HTML/Markdown renderers below and any future `to_json` a straight structural
# walk. Self-rendering "special" widgets are NOT Nodes: they are distinct types
# that define `show(::MIME, x)` and splice in as children via `showable`/`show`.
# ============================================================================

# Void (self-closing) elements get no closing tag.
const VOID_ELEMENTS = Set{Symbol}((
    :area, :base, :br, :col, :command, :embed, :hr, :img, :input, :keygen,
    :link, :meta, :param, :source, :track, :wbr,
))

# Attribute names: underscores become hyphens (`hx_get` → `hx-get`). The
# hyperscript `_` kwarg therefore arrives as `-` and is remapped back to `_`
# during HTML rendering (see `show`).
_attr_symbol(k) = Symbol(replace(string(k), '_' => '-'))


"""
    Raw(html::AbstractString)

Mark complete, trusted HTML/JS/CSS bytes for verbatim emission when used as an
HTML [`Node`](@ref) child. Ordinary strings are escaped by default; use `Raw`
only when the value is entirely server-owned and is already valid for its HTML
context.

`Raw` does not disable attribute-value escaping. It is not a substitute for
context-aware escaping of untrusted values interpolated into HTML, JavaScript,
or CSS.

# Example
```julia
h.div(Raw("<em>trusted markup</em>"))
h.script(Raw("console.log('trusted program')"))
```
"""
struct Raw
    html::String
end

Raw(html::AbstractString) = Raw(String(html))
Base.String(raw::Raw) = raw.html
Base.print(io::IO, raw::Raw) = print(io, raw.html)
Base.show(io::IO, ::MIME"text/html", raw::Raw) = print(io, raw.html)

"""
    Node(tag, children...; attributes...)

Immutable HTML node. Keyword arguments become HTML attributes (underscores are
converted to hyphens, e.g. `hx_get` → `hx-get`). Attributes set to `nothing` or
`false` are omitted; `true` renders as `name="true"` (browsers treat the quoted
value as truthy). Positional arguments become children. A vector, tuple or
generator argument holds children: its elements become children in order, at
any depth, so a long child list can be passed as one vector instead of
splatted, a pair `(h.dt(term), h.dd(text))` gives two children, and
`h.ul(h.li(x) for x in xs)` one `li` per `x`. A `nothing` child (or element)
is dropped, as a `nothing` attribute is, so an optional child is written
`cond ? h.p("x") : nothing`. A pair `content => id` whose content is markup is
that content with the id: the element [`auto`](@ref) swaps out of band, in its
place in a page.

Use call syntax to append children or merge attributes:

    node = h.div(class="container")
    node("child text")   # returns a new Node; original is unchanged

During HTML rendering, [`HyperscriptString`](@ref) children are moved to the `_`
attribute (for [hyperscript](https://hyperscript.org/)).

Ordinary child text and attribute values are HTML-escaped. Children that define
their own `show(::MIME"text/html", ...)` method render structurally; wrap only
complete, trusted literal markup or program text in [`Raw`](@ref).

The fields are read with [`tag`](@ref), [`attrs`](@ref) and [`children`](@ref).
"""
struct Node
    tag::Symbol
    attrs::OrderedDict{Symbol,Any}
    children::Vector{Any}
    # Canonical inner constructor: keys already hyphenated, types exact.
    Node(tag::Symbol, attrs::OrderedDict{Symbol,Any}, children::Vector{Any}) = new(tag, attrs, children)
end

# Field accessors (the public read surface; `n.attrs[k]` etc. also work).

"""
    tag(n::Node) -> Symbol

The element name of `n`, e.g. `:div` for `h.div(...)`.
"""
tag(n::Node)      = getfield(n, :tag)

"""
    attrs(n::Node) -> OrderedDict{Symbol,Any}

The attributes of `n`, in insertion order, with hyphenated keys (`:var"data-id"`).
The returned dictionary is the node's own field — copy it before mutating.
"""
attrs(n::Node)    = getfield(n, :attrs)

"""
    children(n::Node) -> Vector{Any}

The children of `n`, in document order. The returned vector is the node's own
field — copy it before mutating.
"""
children(n::Node) = getfield(n, :children)

# The value of attribute `key`, or `nothing` when it is not there. A node rebuilt
# from parts may hold a `nothing` or `false`, which the builders leave out.
_attr(n::Node, key::Symbol) = _given(get(attrs(n), key, nothing))
# Whether a boolean attribute is set. Its presence alone sets it, so the string
# "false" stands for leaving it out.
_flag(n::Node, key::Symbol) = (v = _attr(n, key); !(v === nothing || v == "false"))

# A pair `content => id` is what `auto` swaps out of band. As a child it is in its
# place already, so it is the same element without `hx-swap-oob`: htmx would take
# a marked one out of a page it loads, and drop it where the old page has no such
# id. The builders put the element in, so whatever reads a node's children (a
# Markdown table's rows) meets a node. A pair of plain values
# (`h.td("a" => 1)`) is data and stays its text: as an element it would show only
# its first half.
_pair_child(p::Pair) = _is_markup(first(p)) && !showable(MIME"text/html"(), p) ?
    _with_id(first(p), last(p)) : p
_with_id(content::Node, id) = content(; id)
_with_id(content, id) = h.div(content; id)
_is_markup(::Node) = true
_is_markup(::Union{Nothing,AbstractString}) = false
_is_markup(p::Pair) = _is_markup(first(p))
# A generator can be read only once, so it is not looked into.
_is_markup(::Base.Generator) = true
_is_markup(c) = showable(MIME"text/html"(), c) || _holds_children(c) && any(_is_markup, c)

# A node's child in the format `m`, for every serializer: its own `show` when it
# has one for `m`, else its text, escaped as `m` needs (`_show_text`). So an
# ordinary value renders inside a node without HTMX advertising the format for
# the value itself. A hyperscript child is browser code: HTML writes it as the
# `_` attribute (see `_html_hyperscript`), and no format has it as content.
# Nodes and strings are most children, and need no `showable`, which costs more
# than writing them.
_show_child(io, m, c::Node) = show(io, m, c)
_show_child(io, m, c::String) = _show_text(io, m, c)
_show_child(io, m, ::HyperscriptString) = nothing
_show_child(io, m, c) =
    showable(m, c) ? show(io, m, c) : _show_text(io, m, c isa AbstractString ? c : string(c))

# Whether a collection is written element by element in the format `m`. The
# builders keep a matrix as one child: HTML writes it as its text (`[1 2; 3 4]`),
# the other formats write its elements.
_by_element(m, c) = _holds_children(c) || c isa AbstractArray
_by_element(::MIME"text/html", c) = _holds_children(c)

# The node that a serializer reads: `n` as the builders would have made it. They
# splice collections, place pairs and drop `nothing`. A node rebuilt from its
# parts may still hold any of them, and renders as if it did not. So each format
# passes a node through here before it looks at the children. A collection with
# its own display in `m` stays one child. `deep` covers the nodes below `n` too,
# for a writer that looks further down than its own children. A node that is flat
# already, as nearly every one is, comes back as it is.
function _flat(m, n::Node, deep=false)
    kids = children(n)
    all(c -> _one_child(m, c), kids) || (kids = _splice!(Any[], m, kids))
    if deep
        for i in eachindex(kids)
            c = kids[i]
            c isa Node || continue
            flat = _flat(m, c, true)
            flat === c && continue
            kids === children(n) && (kids = copy(kids))
            kids[i] = flat
        end
    end
    kids === children(n) ? n : Node(tag(n), attrs(n), kids)
end
_one_child(m, c) = c isa Union{Node,String} || !(c === nothing || c isa Pair || _spliced(m, c))
# A plain array of nodes is shown by HTMX's own method, which writes the elements.
_spliced(m, c) = _by_element(m, c) && (c isa StridedArray{Node} || !showable(m, c))
function _splice!(out, m, xs)
    for c in xs
        c isa Pair && (c = _pair_child(c))
        c === nothing && continue
        _spliced(m, c) ? _splice!(out, m, c) : push!(out, c)
    end
    out
end

# Normalizing 3-arg form: accepts any tag / dict / iterable of children and
# coerces to the canonical field types (hyphenating attribute keys). Used when
# rebuilding a node from already-extracted parts.
Node(tag, attrs::AbstractDict, children) =
    Node(Symbol(tag),
         OrderedDict{Symbol,Any}(_attr_symbol(k) => v for (k, v) in attrs),
         collect(Any, children))

# Builder form behind `h.tag(...)`: filters/stringifies kwargs into attributes
# and flattens positional children.
Node(tag, args...; kwargs...) =
    Node(Symbol(tag),
         _attributes!(OrderedDict{Symbol,Any}(), kwargs),
         _flatten(args))

# Call syntax appends children / merges attributes, returning a NEW node
# (the original's vectors and dict are left untouched).
(n::Node)(args...; kwargs...) =
    Node(tag(n),
         _attributes!(copy(attrs(n)), kwargs),
         vcat(children(n), _flatten(args)))

"""
    h(tag, children...; attributes...)
    h.tag(children...; attributes...)

Create an HTML [`Node`](@ref). The property-access form `h.div(...)` is the
standard way to build elements:

    h.div(class="container")(
        h.h1("Title"),
        h.p("Paragraph")
    )

Keyword arguments become attributes (underscores → hyphens). Positional arguments
become children. A vector, tuple or generator argument holds children: its
elements become children in order, at any depth, so a long child list can be
passed as one vector instead of splatted, and `h.dl([(h.dt(k), h.dd(v)) for
(k, v) in pairs])` writes `dt, dd, dt, dd`. A `nothing` child (or element) is
dropped, so `cond ? h.p("x") : nothing` writes the paragraph or nothing. Attributes set
to `nothing` or `false` are omitted; `true` renders as `name="true"` (browsers
treat the quoted value as truthy).
"""
h(tag, args...; kwargs...) = Node(tag, args...; kwargs...)
Base.getproperty(::typeof(h), tag::Symbol) = (args...; kwargs...)->h(tag, args...; kwargs...)
