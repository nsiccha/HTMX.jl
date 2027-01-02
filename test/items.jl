using TestItemRunner

# Shared imports and rendering helpers are spliced independently into every
# test item, so each `@testitem` stays isolated while avoiding repeated setup.
@testsnippet HTMXTestHelpers begin
    using HTMX
    # Render a `Node` to its HTML / Markdown string form.
    html(node) = repr("text/html", node)
    to_md(node) = repr("text/markdown", node)
    hxml(node) = repr("application/vnd.hyperview+xml", node)
    # Foreign renderers write their own text and delegate Markdown content.
    write_md(io, m, text::AbstractString) = print(io, text)
    write_md(io, m, content) = show(io, m, content)

    # Minimal dependency-free XML well-formedness check: start tags are
    # balanced and properly nested.
    function well_formed_xml(s)
        stack = String[]
        i = firstindex(s)
        while true
            lt = findnext('<', s, i)
            lt === nothing && break
            gt = findnext('>', s, lt)
            gt === nothing && return false
            body = strip(s[nextind(s, lt):prevind(s, gt)])
            if startswith(body, '/')
                isempty(stack) && return false
                pop!(stack) == strip(body[nextind(body, firstindex(body)):end]) ||
                    return false
            elseif !endswith(body, '/')
                push!(stack, String(first(split(body))))
            end
            i = nextind(s, gt)
        end
        isempty(stack)
    end
end

# ================================================================
# Basic node creation
# ================================================================

"""
The `h.<tag>(...)` builder produces plain nodes whose HTML rendering wraps the
children in matching open/close tags, concatenating multiple children.
"""
@testitem "h - basic node creation" setup=[HTMXTestHelpers] tags=[:unit, :nodes] begin
    @test html(h.div()) == "<div></div>"
    @test html(h.p("hello")) == "<p>hello</p>"
    @test html(h.span("a", "b")) == "<span>ab</span>"
end

"""
Keyword arguments to the builder become HTML attributes, emitted in insertion
order.
"""
@testitem "h - attributes" setup=[HTMXTestHelpers] tags=[:unit, :nodes, :attributes] begin
    @test html(h.div(class="foo")) == "<div class=\"foo\"></div>"
    @test html(h.a(href="/page")) == "<a href=\"/page\"></a>"
    @test html(h.div(class="foo", id="bar")) == "<div class=\"foo\" id=\"bar\"></div>"
end

"""
Attributes supplied at construction and children supplied via the call syntax
render together on the same element.
"""
@testitem "h - attributes and children combined" setup=[HTMXTestHelpers] tags=[:unit, :nodes] begin
    node = h.div(class="container")("child text")
    @test html(node) == "<div class=\"container\">child text</div>"
end

"""
Nodes passed as children nest as child elements in the rendered HTML.
"""
@testitem "h - nested nodes" setup=[HTMXTestHelpers] tags=[:unit, :nodes] begin
    node = h.div(h.p("inner"))
    @test html(node) == "<div><p>inner</p></div>"
end

"""
Ordinary text children and attribute values escape HTML metacharacters exactly
once, while nested and otherwise self-rendering HTML children stay structural.
"""
@testitem "HTML escaping defaults" setup=[HTMXTestHelpers] tags=[:unit, :nodes, :attributes, :escaping] begin
    payload = "<&\"'>&"
    escaped = "&lt;&amp;&quot;&#39;&gt;&amp;"

    @test html(h.div(title=payload)(payload)) ==
        "<div title=\"$escaped\">$escaped</div>"
    @test html(h.div(h.span(payload))) ==
        "<div><span>$escaped</span></div>"
    @test html(h.div(Base.HTML("<em>trusted & structural</em>"))) ==
        "<div><em>trusted & structural</em></div>"
end

"""
`Raw` is the explicit child-only opt-out for complete trusted markup and
script/style bodies. Without it, even raw-text element children are escaped.
"""
@testitem "Raw HTML opt-out" setup=[HTMXTestHelpers] tags=[:unit, :nodes, :escaping, :raw] begin
    markup = "<em data-x=\"a&b\">trusted</em>"
    program = "if (a < b && c > d) console.log(\"ok\")"

    @test String(Raw(markup)) == markup
    @test html(h.div(Raw(markup))) == "<div>$markup</div>"
    @test html(h.script(Raw(program))) == "<script>$program</script>"
    @test html(h.script(program)) ==
        "<script>if (a &lt; b &amp;&amp; c &gt; d) console.log(&quot;ok&quot;)</script>"
    @test html(h.div(data_value=Raw("<b>&"))) ==
        "<div data-value=\"&lt;b&gt;&amp;\"></div>"
end

# ================================================================
# Call syntax
# ================================================================

"""
Calling a node appends children and returns a new node; the original is left
unchanged (immutable wrapping).
"""
@testitem "Node - call syntax appends children" setup=[HTMXTestHelpers] tags=[:unit, :nodes] begin
    node = h.ul()
    node2 = node(h.li("one"), h.li("two"))
    @test html(node2) == "<ul><li>one</li><li>two</li></ul>"
    # original is unchanged (immutable wrapping)
    @test html(node) == "<ul></ul>"
end

"""
Calling a node with keyword arguments merges them into the node's attributes.
"""
@testitem "Node - call syntax merges attributes" setup=[HTMXTestHelpers] tags=[:unit, :nodes, :attributes] begin
    node = h.div(class="a")
    node2 = node(id="b")
    @test occursin("class=\"a\"", html(node2))
    @test occursin("id=\"b\"", html(node2))
end

"""
A vector positional child is spliced into the child list, in both
the builder and the call form — so a long child list can be passed as one
vector instead of splatted, holding the same children and rendering
byte-identical HTML.
"""
@testitem "Vector children are flattened" setup=[HTMXTestHelpers] tags=[:unit, :nodes] begin
    kids = Any[h.div(class="x")("item $k") for k in 1:10]
    @test HTMX.children(h.div(class="c")(kids)) == kids
    @test HTMX.children(h.div(kids; class="c")) == kids
    @test html(h.div(class="c")(kids...)) == html(h.div(class="c")(kids))
    # mixed scalar + vector, empty vector, "" entries, escaped text
    m1 = h.div("a", ["b", "c"], "", "<&>", Any[])
    m2 = h.div("a", "b", "c", "", "<&>")
    @test HTMX.children(m1) == HTMX.children(m2)
    @test html(m1) == html(m2)
end

"""
A `nothing` child is dropped by the builder, as a `nothing` attribute is: an
optional child written `cond ? x : nothing` leaves no "nothing" text in the
HTML, Markdown or HXML output. This holds for positional children, `nothing`
elements of a vector argument, and children appended through the call syntax.
"""
@testitem "nothing children are dropped" setup=[HTMXTestHelpers] tags=[:unit, :nodes] begin
    n = h.div("a", nothing, "b")
    @test HTMX.children(n) == ["a", "b"]
    @test html(n) == "<div>ab</div>"
    @test to_md(n) == "ab"
    @test hxml(h.div("a", nothing, h.p("x"), nothing)) ==
          hxml(h.div("a", h.p("x")))
    # vector argument, call syntax, a lone `nothing`
    @test html(h.ul([h.li("1"), nothing, h.li("2")])) == "<ul><li>1</li><li>2</li></ul>"
    @test html(h.ul(Union{Nothing,HTMX.Node}[nothing, h.li("1")])) == "<ul><li>1</li></ul>"
    @test html(h.div("a")(nothing, "b")) == "<div>ab</div>"
    @test HTMX.children(h.p(nothing)) == []
    # Markdown block structure ignores the dropped child
    @test to_md(h.div(h.p("x"), nothing, h.p("y"))) == to_md(h.div(h.p("x"), h.p("y")))
    # the reported shape: an optional child written with a ternary
    show_x = false
    @test html(h.div("a", show_x ? h.p("x") : nothing, "b")) == "<div>ab</div>"
end

"""
A tuple, a vector inside the children or a generator holds children: its
elements are spliced in order, at any depth, by the builder and the call
syntax, so every serializer writes the nodes. Before, such a value was one
child, and HTML, Markdown and HXML all wrote its Julia `repr`
(`(HTMX.Node(:dt, …), HTMX.Node(:dd, …))`). The reported shape is a definition
list built from `(dt, dd)` pairs, splatted or passed as one vector (snag
`tuple-child-of-a-93bb4a5d`). Splicing stays linear in the child count, and a
tuple child of any length or mix shares one compiled method.
"""
@testitem "tuple, nested and generator children are spliced" setup=[HTMXTestHelpers] tags=[:unit, :nodes] begin
    G = [("a", "Alpha", "first"), ("b", "Beta", "second")]
    pairs = [(h.dt(id = k)(t), h.dd(x)) for (k, t, x) in G]
    flat = h.dl(h.dt(id = "a")("Alpha"), h.dd("first"), h.dt(id = "b")("Beta"), h.dd("second"))
    @test html(flat) == "<dl><dt id=\"a\">Alpha</dt><dd>first</dd><dt id=\"b\">Beta</dt><dd>second</dd></dl>"
    for n in (h.dl(pairs...), h.dl(pairs), h.dl()(pairs...), h.dl()(pairs), h.dl(p for p in pairs))
        @test HTMX.children(n) == Any[x for p in pairs for x in p]  # the same node objects, in order
        @test html(n) == html(flat)
        @test to_md(n) == to_md(flat)
        @test hxml(n) == hxml(flat)
        @test !occursin("Node(", html(n) * to_md(n) * hxml(n))
    end
    # a tuple argument, nested vectors, a generator
    @test html(h.p(("x", h.br(), h.small("y")))) == "<p>x<br><small>y</small></p>"
    @test html(h.div([[h.p("1"), h.p("2")], [h.p("3")]])) == "<div><p>1</p><p>2</p><p>3</p></div>"
    @test hxml(h.div([[h.p("1")], (h.p("2"),)])) == hxml(h.div(h.p("1"), h.p("2")))
    @test html(h.ul(h.li(x) for x in ("a", "b"))) == "<ul><li>a</li><li>b</li></ul>"
    @test to_md(h.ul(h.li(x) for x in ("a", "b"))) == to_md(h.ul(h.li("a"), h.li("b")))
    # any depth and mix, with `nothing` dropped wherever it sits; a splice that
    # starts mid-vector after dropped `nothing`s keeps the order
    @test HTMX.children(h.div("a", Any[nothing, ("b", nothing, ["c", (nothing, "d")]), "e"], nothing, ("f",))) ==
          ["a", "b", "c", "d", "e", "f"]
    @test HTMX.children(h.div(Any["a", nothing, "b", ("c", "d"), nothing, "e", ["f"]])) ==
          ["a", "b", "c", "d", "e", "f"]
    @test HTMX.children(h.div(Union{Nothing,Tuple{String,String}}[("a", "b"), nothing, ("c", "d")])) ==
          ["a", "b", "c", "d"]
    @test HTMX.children(h.div((), Any[], (nothing,), [()])) == []
    @test HTMX.children(h.div(view(Any["x", ("a", "b"), "c"], 2:3))) == ["a", "b", "c"]
    # hyperscript inside a tuple still moves to the `_` attribute
    hs = HTMX.HyperscriptString("on click log 1")
    @test html(h.div((hs, "x"))) == html(h.div(hs, "x")) == "<div _=\"\non click log 1\">x</div>"
    # a vector whose elements are each one child appends as it is
    @test HTMX._one_child_each(HTMX.Node) && HTMX._one_child_each(String)
    @test !HTMX._one_child_each(Any) && !HTMX._one_child_each(Tuple{HTMX.Node,HTMX.Node}) &&
          !HTMX._one_child_each(Union{Nothing,HTMX.Node}) && !HTMX._one_child_each(Vector{HTMX.Node})
    # the exact-parts constructor keeps its children as given
    @test HTMX.children(HTMX.Node(:div, Dict(), [("a", "b")])) == [("a", "b")]
    # one compiled method for every tuple child that arrives through a dynamic call
    m = which(HTMX._push_flat!, Tuple{Vector{Any},Tuple})
    instances() = Set(mi.specTypes for mi in Base.specializations(m))
    HTMX._flatten(Base.inferencebarrier(((h.b("warm"), "up"),)))
    before = instances()
    for n in 13:24                          # tuple lengths no other item builds
        HTMX._flatten(Base.inferencebarrier((ntuple(i -> isodd(i) ? "t$i" : h.em("e$i"), n),)))
    end
    @test instances() == before
    # linear: doubling the pairs roughly doubles allocation
    small = [(h.dt("t$k"), h.dd("d$k")) for k in 1:1000]
    large = [(h.dt("t$k"), h.dd("d$k")) for k in 1:2000]
    h.dl(small)  # warmup
    @test @allocated(h.dl(large)) < 3 * @allocated(h.dl(small))
    mixed_small = Any[small; nothing]
    mixed_large = Any[large; nothing]
    h.dl(mixed_small)
    @test @allocated(h.dl(mixed_large)) < 3 * @allocated(h.dl(mixed_small))
end

"""
Varargs child collection is linear in the child count: doubling the children
roughly doubles allocation instead of quadrupling it (folding `vcat` across
the arguments is quadratic).
"""
@testitem "varargs children scale linearly" setup=[HTMXTestHelpers] tags=[:unit, :nodes] begin
    small = Any[h.div("item $k") for k in 1:1000]
    large = Any[h.div("item $k") for k in 1:2000]
    h.div()(small...)  # warmup
    a_small = @allocated h.div()(small...)
    a_large = @allocated h.div()(large...)
    @test a_large < 3 * a_small
end

"""
Collecting positional children compiles once, not once per child count and
mix: the children's tuple type changes with every shape a page builds
(`NTuple{83,Node}`, `Tuple{String,Node,String}`), and the vararg builders hand
it over through a dynamic call. Specializing on it was a runtime compile per
shape in every fresh process of an app; now every such shape shares one
method instance.
"""
@testitem "children of any count and mix share one compiled collector" setup=[HTMXTestHelpers] tags=[:unit, :nodes] begin
    flatten = only(methods(HTMX._flatten))
    instances() = Set(mi.specTypes for mi in Base.specializations(flatten))
    HTMX._flatten(Base.inferencebarrier((h.b("warm"), "up")))
    before = instances()
    shapes = Any[]
    for n in 13:24                          # child counts no other item builds
        push!(shapes, ntuple(_ -> h.td("x"), n))
        push!(shapes, ntuple(i -> isodd(i) ? "t$i" : h.em("e$i"), n))
        push!(shapes, (ntuple(_ -> nothing, n)..., h.b("b"), ["c", nothing]))
    end
    for t in shapes                         # a dynamic call, as the builders make
        HTMX._flatten(t)
    end
    @test instances() == before
    @test HTMX._flatten(last(shapes)) == Any[last(shapes)[end-1], "c"]
    # the builders still flatten in order, spliced vectors and dropped nothings
    @test html(h.p("x", nothing, h.b("y"), ["z", nothing])) == "<p>x<b>y</b>z</p>"
    @test html(h.tr([h.td("$i") for i in 1:30]...)) ==
          "<tr>" * join("<td>$i</td>" for i in 1:30) * "</tr>"
end

# ================================================================
# Attribute handling
# ================================================================

"""
Underscores in attribute names are rewritten to hyphens, so `hx_get` and
`data_foo` emit the HTMX/data attribute conventions `hx-get` and `data-foo`.
"""
@testitem "Underscore-to-hyphen in attribute names" setup=[HTMXTestHelpers] tags=[:unit, :attributes] begin
    node = h.div(hx_get="/endpoint")
    @test occursin("hx-get=\"/endpoint\"", html(node))

    node2 = h.div(data_foo="bar")
    @test occursin("data-foo=\"bar\"", html(node2))
end

"""
A string attribute value is preserved verbatim (`hx-swap-oob="true"` is the
correct HTMX form, not a bare attribute), while a genuine boolean attribute
given the string `"false"` is omitted entirely.
"""
@testitem "Boolean attributes" setup=[HTMXTestHelpers] tags=[:unit, :attributes] begin
    # A string value is kept verbatim — hx-swap-oob="true" is meaningful.
    node = h.div(hx_swap_oob="true")
    rendered = html(node)
    @test occursin("hx-swap-oob=\"true\"", rendered)

    # A boolean attribute given "false" is omitted entirely.
    node2 = h.div(hidden="false")
    rendered2 = html(node2)
    @test !occursin("hidden", rendered2)
end

"""
Attributes whose value is `nothing` are dropped from the output, both as a
keyword-only attribute and when mixed with real attributes.
"""
@testitem "nothing attributes are omitted" setup=[HTMXTestHelpers] tags=[:unit, :attributes] begin
    node = h.option("x"; selected=nothing)
    rendered = html(node)
    @test !occursin("selected", rendered)
    @test occursin(">x<", rendered)

    node2 = h.input(; type="text", disabled=nothing, class="foo")
    rendered2 = html(node2)
    @test occursin("type=\"text\"", rendered2)
    @test occursin("class=\"foo\"", rendered2)
    @test !occursin("disabled", rendered2)
end

"""
A `Bool` attribute value renders as `name="true"` when `true` (browsers treat
the quoted value as set) and is omitted entirely when `false`.
"""
@testitem "Bool attribute values" setup=[HTMXTestHelpers] tags=[:unit, :attributes] begin
    node = h.input(; checked=true)
    rendered = html(node)
    @test occursin("checked=\"true\"", rendered)

    node2 = h.input(; checked=false)
    rendered2 = html(node2)
    @test !occursin("checked", rendered2)
end

"""
`nothing` and `Bool` attribute semantics also hold when the attributes are
supplied through the call syntax: `nothing` is dropped and `true` renders as
`name="true"`.
"""
@testitem "nothing/Bool attributes via call syntax" setup=[HTMXTestHelpers] tags=[:unit, :attributes] begin
    node = h.div(class="a")(; selected=nothing, hidden=true)
    rendered = html(node)
    @test occursin("class=\"a\"", rendered)
    @test !occursin("selected", rendered)
    @test occursin("hidden=\"true\"", rendered)
end

# ================================================================
# Hyperscript
# ================================================================

"""
`HyperscriptString` is an `AbstractString` that round-trips through `String`
and concatenates back into a `HyperscriptString`.
"""
@testitem "HTMX.HyperscriptString" setup=[HTMXTestHelpers] tags=[:unit, :hyperscript] begin
    hs = HTMX.HyperscriptString("on click toggle .active")
    @test hs isa AbstractString
    @test String(hs) == "on click toggle .active"
    @test length(hs) == length("on click toggle .active")

    hs2 = HTMX.HyperscriptString("a") * HTMX.HyperscriptString("b")
    @test hs2 isa HTMX.HyperscriptString
    @test String(hs2) == "ab"
end

"""
A `HyperscriptString` child is emitted as the hyperscript `_` attribute rather
than as text content.
"""
@testitem "Hyperscript _ attribute via HyperscriptString children" setup=[HTMXTestHelpers] tags=[:unit, :hyperscript] begin
    hs = HTMX.HyperscriptString("on click log 'hi'")
    node = h.div(hs)
    rendered = html(node)
    @test occursin("_=", rendered)
    @test occursin("on click log &#39;hi&#39;", rendered)
end

"""
The `HyperscriptString` payload lands inside the `_` attribute, never as the
element's text body.
"""
@testitem "HyperscriptString children move to _ attribute" setup=[HTMXTestHelpers] tags=[:unit, :hyperscript] begin
    hs = HTMX.HyperscriptString("on click toggle .active")
    node = h.button(hs)
    rendered = html(node)
    @test occursin("_=", rendered)
    @test occursin("on click toggle .active", rendered)
    @test !occursin(">on click toggle .active<", rendered)
end

"""
Multiple `HyperscriptString` children concatenate into a single `_` attribute.
"""
@testitem "Multiple HyperscriptString children concatenate" setup=[HTMXTestHelpers] tags=[:unit, :hyperscript] begin
    hs1 = HTMX.HyperscriptString("on click log 'a'")
    hs2 = HTMX.HyperscriptString("on load log 'b'")
    node = h.div(hs1, hs2)
    rendered = html(node)
    @test occursin("on click log &#39;a&#39;", rendered)
    @test occursin("on load log &#39;b&#39;", rendered)
end

"""
Rendering preserves attribute order and the input containers, including exact-
parts nodes with both spellings of the hyperscript attribute. Fragment assembly
allocates linearly instead of copying the growing prefix for every fragment.
"""
@testitem "Hyperscript streaming preserves inputs and scales linearly" setup=[HTMXTestHelpers] tags=[:unit, :hyperscript, :escaping] begin
    using OrderedCollections: OrderedDict
    hs = HTMX.HyperscriptString("on click log '<&>'")
    a = OrderedDict{Symbol,Any}(:id => "x", :_ => "old", :class => "c", :- => "new")
    kids = Any["before", hs, h.span("after")]
    node = Node(:div, a, kids)
    original_a, original_kids = copy(a), copy(kids)
    expected = "<div id=\"x\" _=\"new\non click log &#39;&lt;&amp;&gt;&#39;\" class=\"c\">before<span>after</span></div>"
    @test html(node) == html(node) == expected
    @test a == original_a && kids == original_kids
    @test html(h.div("body", hs; _="start", id="x")) ==
        "<div id=\"x\" _=\"start\non click log &#39;&lt;&amp;&gt;&#39;\">body</div>"
    small = h.div(fill(hs, 400))
    large = h.div(fill(hs, 800))
    html(small); html(large)
    @test (@allocated html(large)) < 3 * (@allocated html(small))
end

"""
HTML and XML stream exactly-once escaping for Unicode, existing entities and
special characters, while keeping their different apostrophe spellings.
"""
@testitem "Streaming escaping preserves HTML and XML text" setup=[HTMXTestHelpers] tags=[:unit, :escaping, :hxml] begin
    source = "Grüße 世界 😀 &amp; < > \" '"
    @test html(h.p(source; title=source)) ==
        "<p title=\"Grüße 世界 😀 &amp;amp; &lt; &gt; &quot; &#39;\">Grüße 世界 😀 &amp;amp; &lt; &gt; &quot; &#39;</p>"
    @test hxml(h.p(source)) ==
        "<text style=\"p\">Grüße 世界 😀 &amp;amp; &lt; &gt; &quot; &apos;</text>"
    @test hxml(h.img(; src=source)) ==
        "<image style=\"img\" source=\"Grüße 世界 😀 &amp;amp; &lt; &gt; &quot; &apos;\" />"
end

@testitem "unescape decodes character references" setup=[HTMXTestHelpers] tags=[:unit, :escaping] begin
    # It reads back what the HTML and the Hyperview XML writer escape.
    text = "Grüße <b class=\"x\">A&B's</b> &amp; 😀"
    @test HTMX.unescape(match(r"<p>(.*)</p>"s, html(h.p(text)))[1]) == text
    @test HTMX.unescape(match(r"title=\"([^\"]*)\"", html(h.p(; title=text)))[1]) == text
    @test HTMX.unescape(match(r">(.*)</text>"s, hxml(h.p(text)))[1]) == text

    @test HTMX.unescape("&lt;&gt;&amp;&quot;&apos;") == "<>&\"'"
    @test HTMX.unescape("1&nbsp;&ndash;&mdash;&minus;") == "1\u00a0\u2013\u2014\u2212"
    @test HTMX.unescape("&#39;&#039;&#x27;&#X27;&#10;&#x1F600;") == "'"^4 * "\n😀"
    # Each reference is read once.
    @test HTMX.unescape("&amp;lt;&amp;#39;") == "&lt;&#39;"
    # What is no known reference stays, also a number that is no character.
    for s in ("", "a & b", "/x?a=1&b=2", "&amp", "&;", "&#;", "&#x;", "&unknown;",
              "&AMP;", "&#xD800;", "&#x110000;", "&#99999999999999999999;")
        @test HTMX.unescape(s) == s
    end
    @test HTMX.unescape(SubString("x&amp;y", 2)) === "&y"
end

"""
The `@__str` string macro constructs a `HyperscriptString` literal.
"""
@testitem "@__str macro" setup=[HTMXTestHelpers] tags=[:unit, :hyperscript] begin
    hs = @__str "hello world"
    @test hs isa HTMX.HyperscriptString
    @test String(hs) == "hello world"
end

# ================================================================
# auto function
# ================================================================

"""
`auto` renders strings verbatim and joins a vector of strings with newlines.
"""
@testitem "auto - basic conversions" setup=[HTMXTestHelpers] tags=[:unit, :auto] begin
    @test auto("hello"; wrap=identity) == "hello"
    @test auto(["a", "b"]; wrap=identity) == "a\nb"
end

"""
`auto` maps a `content => id` pair to an out-of-band swap `div` carrying the id
and `hx-swap-oob` marker.
"""
@testitem "auto - Pair creates OOB swap div" setup=[HTMXTestHelpers] tags=[:unit, :auto] begin
    result = auto("content" => "my-id"; wrap=identity)
    @test occursin("id=\"my-id\"", result)
    @test occursin("hx-swap-oob", result)
    @test occursin("content", result)
end

"""
A `content => id` pair among a node's children is the element `auto` swaps out
of band, in its place: with the id, without `hx-swap-oob` and the `<template>`
around table parts. Every format reads it as that node, in a node rebuilt from
its parts too.
"""
@testitem "a pair child is its content with the id" setup=[HTMXTestHelpers] tags=[:unit, :nodes, :auto, :markdown, :hxml] begin
    section = h.section(h.p("rows"); class="wide")
    pair = section => "results"
    placed = h.section(h.p("rows"); class="wide", id="results")
    @test html(h.main(h.p("saved"), pair)) ==
        "<main><p>saved</p><section class=\"wide\" id=\"results\"><p>rows</p></section></main>"
    saved = h.p("saved")
    rebuilt(kids...) = Node(:main, Dict(), Any[kids...])
    for page in (h.main(saved, pair), h.main([saved, pair]), h.main((saved, pair)),
                 h.main(x for x in (saved, pair)), h.main(saved, [pair]), h.main(saved)(pair),
                 h.main(Any[saved, nothing, pair]), rebuilt(saved, pair), rebuilt([saved, pair]))
        for format in (html, to_md, hxml)
            @test format(page) == format(h.main(saved, placed))
        end
    end
    for inline in (h.main("a ", h.b("b") => "x", " c"), rebuilt("a ", h.b("b") => "x", " c")), format in (html, to_md, hxml)
        @test format(inline) == format(h.main("a ", h.b("b"; id="x"), " c"))
    end
    @test !haskey(HTMX.attrs(section), :id)
    @test all(c -> c isa Node, HTMX.children(h.main([pair, pair])))

    # A Markdown table reads its rows' tags.
    table(row) = h.table(h.thead(h.tr(h.th("n"))), h.tbody(row))
    row = h.tr(h.td("5"))
    @test html(table(row => "row-5")) == html(table(row(; id="row-5")))
    @test !occursin("template", html(table(row => "row-5")))
    @test to_md(table(row => "row-5")) == to_md(table(row(; id="row-5")))
    @test occursin("| 5 |", to_md(table(row => "row-5")))

    # Content that is no node gets the `div` that `auto` gives it.
    for content in (HTMX.Raw("<b>x</b>"), [h.b("x"), " y"], (h.b("x"), " y"), h.p("x") => "inner")
        @test html(h.main(content => "slot")) == html(h.main(h.div(content; id="slot")))
        @test auto(content => "slot"; wrap=identity) == html(h.div(content; id="slot", hx_swap_oob="true"))
    end
    @test html(h.main((h.li(x) for x in 1:2) => "slot")) ==
        "<main><div id=\"slot\"><li>1</li><li>2</li></div></main>"

    # Out of band is what `auto` gets: the value itself or an array's element.
    @test auto(Any[h.p("saved"), pair]; wrap=identity) == "<p>saved</p>\n" *
        "<section class=\"wide\" id=\"results\" hx-swap-oob=\"true\"><p>rows</p></section>"
end

"""
A pair of plain values is data. As an element it would show its first half
only, so it stays text, as does any pair whose type has its own `show`.
"""
@testitem "a pair of plain values is text" setup=[HTMXTestHelpers] tags=[:unit, :nodes, :markdown, :hxml] begin
    for pair in ("a" => 1, :a => "b", 1 => 2, [1, 2] => "a", nothing => "a", ("a", 1) => "b")
        for td in (h.td(pair), h.td([pair]), h.td(Any[pair]), Node(:td, Dict(), Any[pair])), format in (html, to_md, hxml)
            @test format(td) == format(h.td(string(pair)))
        end
    end
    struct Labelled end
    Base.show(io::IO, ::MIME"text/html", ::Labelled) = print(io, "<i>content</i>")
    Base.show(io::IO, ::MIME"text/html", ::Pair{Labelled,Int}) = print(io, "<i>pair</i>")
    @test html(h.p(Labelled() => 1)) == "<p><i>pair</i></p>"
    @test html(h.p(Labelled() => "1")) == "<p><div id=\"1\"><i>content</i></div></p>"
end

"""
Arbitrary objects (e.g. a `Node`) are rendered by `auto` through their
`text/html` representation.
"""
@testitem "auto - arbitrary objects use repr text/html" setup=[HTMXTestHelpers] tags=[:unit, :auto] begin
    node = h.p("test")
    result = auto(node; wrap=identity)
    @test result == "<p>test</p>"
end

"""
The `wrap` keyword is applied to `auto`'s output, allowing a caller-supplied
post-processing transform.
"""
@testitem "auto - wrap function is applied" setup=[HTMXTestHelpers] tags=[:unit, :auto] begin
    result = auto("hello"; wrap=uppercase)
    @test result == "HELLO"
end

"""
Array conversion preserves element order, empty separators, custom dispatch
and one final wrap, including when a nested array defines its own conversion.
"""
@testitem "auto - arrays preserve dispatch and wrapping" setup=[HTMXTestHelpers] tags=[:unit, :auto] begin
    struct CustomValue end
    HTMX.auto(::CustomValue; wrap) = wrap("custom-value")
    struct CustomArray <: AbstractVector{String} end
    Base.size(::CustomArray) = (1,)
    Base.getindex(::CustomArray, ::Int) = "unconverted-array-element"
    HTMX.auto(::CustomArray; wrap) = wrap("custom-array")

    values = Any["raw<b>x</b>", h.p("a & b"), CustomValue(), CustomArray(),
                 [h.span("nested"), "text"]]
    calls = Ref(0)
    wrapped = auto(values; wrap=x -> (calls[] += 1; "BEGIN\n" * x * "\nEND"))
    @test wrapped == "BEGIN\nraw<b>x</b>\n<p>a &amp; b</p>\ncustom-value\ncustom-array\n<span>nested</span>\ntext\nEND"
    @test calls[] == 1
    @test auto(Any[]; wrap=identity) == ""
    @test auto([String[], String[], [""]]; wrap=identity) == "\n\n"
    @test auto(reshape([h.span(string(i)) for i in 1:4], 2, 2); wrap=identity) ==
        "<span>1</span>\n<span>2</span>\n<span>3</span>\n<span>4</span>"

    row = h.tr(h.td("original"); class="row")
    attributes, children = copy(HTMX.attrs(row)), copy(HTMX.children(row))
    @test auto(Any[row => "target", "plain" => "slot"]; wrap=identity) ==
        "<template><tr class=\"row\" id=\"target\" hx-swap-oob=\"true\"><td>original</td></tr></template>\n<div id=\"slot\" hx-swap-oob=\"true\">plain</div>"
    @test HTMX.attrs(row) == attributes
    @test HTMX.children(row) == children
end

"""
A node renders in an array as it does alone, and an error in one reaches the
caller instead of a partial response.
"""
@testitem "auto - node arrays preserve independent rendering" setup=[HTMXTestHelpers] tags=[:unit, :auto] begin
    nodes = [h.p(repeat("long", 100)), h.div(), h.p("é & <x>")]
    @test auto(nodes; wrap=identity) == join(repr.(Ref(MIME"text/html"()), nodes), "\n")

    struct Failing end
    Base.show(::IO, ::MIME"text/html", ::Failing) = error("no HTML")
    calls = Ref(0)
    @test_throws "no HTML" auto([h.p("a"), h.p(Failing())]; wrap=x -> (calls[] += 1; x))
    @test calls[] == 0
end

# ================================================================
# Node primitive (owned by HTMX.jl — no Cobweb wrapper)
# ================================================================

"""
`Node` is HTMX.jl's own primitive: `tag`/`attrs`/`children` expose its parts,
and the call syntax returns a fresh node without mutating the original.
"""
@testitem "Node is the owned primitive" setup=[HTMXTestHelpers] tags=[:unit, :nodes] begin
    n = h.div(class="x")("test")
    @test n isa HTMX.Node
    @test HTMX.tag(n) === :div
    @test HTMX.attrs(n) isa AbstractDict
    @test HTMX.attrs(n)[:class] == "x"
    @test HTMX.children(n) == ["test"]
    # Call syntax returns a new node; the original is unchanged.
    @test HTMX.children(h.div()) == []
end

# ================================================================
# Markdown rendering (Node -> text/markdown via _md dispatch)
# ================================================================

"""
Loading HTMX leaves ordinary Julia data to the display system. A MIME consumer
must never choose HTMX's sibling rendering for a numeric vector.
"""
@testitem "Markdown and HXML - display scope and child methods" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :hxml, :mime] begin
    struct Plain end
    Base.show(io::IO, ::Plain) = print(io, "plain")

    struct CustomVector <: AbstractVector{String} end
    Base.size(::CustomVector) = (1,)
    Base.getindex(::CustomVector, i::Int) = "element"
    Base.show(io::IO, ::MIME"text/markdown", ::CustomVector) = print(io, "custom")
    Base.show(io::IO, ::MIME"application/vnd.hyperview+xml", ::CustomVector) =
        print(io, "<text>custom</text>")

    function check_display()
        mixed = Any["lead ", h.strong("bold"), " ", 2.5]
        nodes = [h.div("a"), h.div("b")]
        for m in (MIME"text/markdown"(), MIME"application/vnd.hyperview+xml"())
            for data in ([1.25, 2.5], [1 2; 3 4], ["ab", "cd"], mixed, Any[h.p("x")],
                         3.14, "value", (; draw=[1.25, 2.5]), Plain())
                @test !showable(m, data)
                @test !applicable(show, IOBuffer(), m, data)
            end
            @test_throws MethodError repr(m, [1.25, 2.5])
            @test showable(m, first(nodes))
            @test showable(m, nodes)
        end
        @test to_md(reshape(nodes, 1, 2)) == "a\n\nb"
        @test hxml(reshape(nodes, 1, 2)) == join(hxml.(nodes))
        @test to_md(h.div(mixed)) == "lead **bold** 2.5"
        @test to_md(h.div(Plain(), " ", 2.5)) == "plain 2.5"
        @test hxml(h.p(Plain(), " & ", 2.5)) == "<text style=\"p\">plain &amp; 2.5</text>"
        @test hxml(Raw("<&>")) == "&lt;&amp;&gt;"

        # Rebuilding a node from its fields can leave arrays unflattened.
        retained = Node(:div, Dict(), Any[mixed])
        @test to_md(retained) == "lead **bold** 2.5"
        @test hxml(retained) == hxml(h.div(mixed))
        @test to_md(Node(:pre, Dict(), Any[Any["x = ", 2.5]])) == "```\nx = 2.5\n```\n"
        @test hxml(Node(:p, Dict(), Any[Any["x < ", 2.5]])) == "<text style=\"p\">x &lt; 2.5</text>"
        custom = Node(:div, Dict(), Any[CustomVector()])
        @test to_md(custom) == "custom"
        @test hxml(custom) == "<view style=\"div\"><text>custom</text></view>"
        @test hxml(Node(:p, Dict(), Any[CustomVector()])) ==
            "<text style=\"p\"><text>custom</text></text>"
    end
    check_display()
end

"""
A node rebuilt from its parts may hold what the builders splice or leave out:
nested collections, `nothing`, and `nothing`/`false` attributes. Every format
renders it as the built node, and only HTML carries hyperscript.
"""
@testitem "rebuilt nodes render as built ones in every format" setup=[HTMXTestHelpers] tags=[:unit, :nodes, :markdown, :hxml] begin
    using OrderedCollections: OrderedDict
    parts(tag, attrs, kids) = Node(tag, OrderedDict{Symbol,Any}(attrs...), collect(Any, kids))
    kids = ("a", h.b("x"), " y", 2)
    built = h.div(kids...)
    for rebuilt in (parts(:div, (), (Any[kids...],)), parts(:div, (), (kids, nothing)),
                    parts(:div, (:id => nothing, :lang => false), (x for x in kids)))
        for format in (html, to_md, hxml)
            @test format(rebuilt) == format(built)
        end
    end
    @test html(parts(:input, (:checked => false, :id => nothing, :value => "v"), ())) ==
        html(h.input(; checked=false, id=nothing, value="v")) == "<input value=\"v\">"
    @test to_md(parts(:figure, (:id => false,), ("x",))) == to_md(h.figure("x"))
    @test to_md(parts(:a, (:href => nothing,), ("x",))) == to_md(h.a("x")) == "x"
    @test hxml(parts(:a, (:href => false, :class => nothing), ("x",))) == hxml(h.a("x"))

    script = HTMX.HyperscriptString("on click log 'x'")
    for absent in (nothing, false)
        @test html(Node(:div, Dict(:_ => absent), ["text"])) == html(h.div("text"))
        @test html(parts(:div, (:_ => absent,), (script, "text"))) == html(h.div(script, "text"))
    end
    # A retained generator is consumed only once, including its ordinary text.
    calls = Ref(0)
    mixed = ((calls[] += 1; x) for x in ("a", (script, h.b("b"))))
    rebuilt = parts(:div, (:- => "start",), (Any[mixed, script],))
    @test html(rebuilt) == html(h.div("a", script, h.b("b"), script; _="start"))
    @test calls[] == 2
    struct Rich <: AbstractVector{String} end
    Base.show(io::IO, ::MIME"text/html", ::Rich) = print(io, "<em>rich</em>")
    Base.show(io::IO, ::MIME"application/vnd.hyperview+xml", ::Rich) = print(io, "<text>rich</text>")
    rich = parts(:div, (), ((Rich(), script),))
    @test html(rich) == html(h.div(Raw("<em>rich</em>"), script))
    @test hxml(rich) == hxml(h.div("rich"))
    @test to_md(h.div(script, "text")) == "text"
    @test to_md(h.a(script, "text"; href="/x")) == "[text](/x)"
    @test hxml(h.div(script, "text")) == hxml(h.div("text"))

    # Elements whose writer looks for certain children find them in a collection
    # or a pair, one level further down too.
    row(x) = h.tr(h.td(x))
    thead = h.thead(h.tr(h.th("n")))
    wrappers = (k -> Any[Any[k...]], k -> Any[Node[k...]], k -> Any[Tuple(k)], k -> Any[(x for x in k)],
                k -> Any[x => "i$i" for (i, x) in enumerate(k)], k -> Any[nothing, Any[(x,) for x in k]])
    for wrap in wrappers, (tag, kids, outer) in (
            (:table, [thead, h.tbody(row("5"), row("6"))], identity),
            (:tbody, [row("5"), row("6")], x -> h.table(thead, x)),
            (:tr, [h.td("5"), h.td("6")], x -> h.table(h.tr(h.th("a"), h.th("b")), x)),
            (:td, [h.b("5"), h.i("6")], x -> h.table(thead, h.tr(x))),
            (:details, [h.summary("s"), h.p("b")], identity),
            (:summary, [h.h2("s"), h.p("b")], x -> h.details(x, h.p("c"))),
            (:figure, [h.p("b"), h.figcaption("c")], identity),
            (:figcaption, [h.b("c"), h.i("d")], x -> h.figure(h.p("b"), x)),
            (:pre, [h.code("x\ny"; class="language-julia")], identity),
            (:section, [h.h2("H"), h.p("b")], x -> h.div(h.a("go"; href="#s"), x(; id="s"))),
            (:ul, [h.li("a"), h.li("b")], identity),
            (:div, [h.time(h.b("t")), h.p("b")], identity))
        given = wrap(kids)
        for format in (html, to_md, hxml)
            @test format(outer(parts(tag, (), given))) == format(outer(h(tag, given...)))
        end
    end
    # A node that is flat already is read as it is.
    flat = h.table(thead, h.tbody(row("5")))
    @test HTMX._flat(MIME"text/markdown"(), flat, true) === flat
end

"""
The builders splice vectors and keep a matrix as one child. HTML writes that
child as its text, Markdown and Hyperview XML write its elements.
"""
@testitem "a matrix child is text in HTML and its elements elsewhere" setup=[HTMXTestHelpers] tags=[:unit, :nodes, :markdown, :hxml] begin
    matrix = [1 2; 3 4]
    @test html(h.div(matrix)) == "<div>[1 2; 3 4]</div>"
    @test to_md(h.div(matrix)) == "1324"
    @test hxml(h.div(matrix)) == hxml(h.div(1, 3, 2, 4))
    mixed = Any[h.b("x") "y"]
    @test to_md(h.div(mixed)) == "**x**y"
    @test hxml(h.div(mixed)) == hxml(h.div(h.b("x"), "y"))
    @test to_md(h.div(zeros(Int, 0, 2))) == ""
end

"""
A type may offer a format for some of its values only (`Base.showable`). A
child that declines the format is written as text in all three.
"""
@testitem "children that decline a format are written as text" setup=[HTMXTestHelpers] tags=[:unit, :nodes, :markdown, :hxml, :mime] begin
    struct Sometimes
        on::Bool
    end
    Base.show(io::IO, x::Sometimes) = print(io, "plain")
    for (m, text) in ((MIME"text/html", "<i>rich</i>"), (MIME"text/markdown", "*rich*"),
                      (MIME"application/vnd.hyperview+xml", "<text>rich</text>"))
        @eval Base.show(io::IO, ::$m, x::Sometimes) = print(io, $text)
        @eval Base.showable(::$m, x::Sometimes) = x.on
    end
    @test html(h.p(Sometimes(true), Sometimes(false))) == "<p><i>rich</i>plain</p>"
    @test to_md(h.p(Sometimes(true), Sometimes(false))) == "*rich*plain\n\n"
    @test hxml(h.p(Sometimes(true), Sometimes(false))) ==
        "<text style=\"p\"><text>rich</text>plain</text>"
end

"""
Emphasis marks hug their content: Markdown reads `**Label: **x` as text with
asterisks, so blanks at either end go outside. Nothing inside a `<pre>` body is
Markdown, so there only the content is written.
"""
@testitem "markdown - emphasis marks touch their content" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.p(h.strong("Label: "), "x")) == "**Label:** x\n\n"
    @test to_md(h.div("Offers close", h.strong(" (no bid from us)"))) == "Offers close **(no bid from us)**"
    @test to_md(h.p("a", h.em(" b "), "c")) == "a *b* c\n\n"
    @test to_md(h.p(h.b("Total: ", 3), " items")) == "**Total: 3** items\n\n"
    @test to_md(h.p("x ", h.strong("a ", h.em("b "), "c "), "d")) == "x **a *b* c** d\n\n"
    @test to_md(h.p("a", h.strong(" ", ""), "b", h.em(), "c")) == "a bc\n\n"
    @test to_md(h.p(h.strong(HTMX.HyperscriptString("on click"), " x "), "y")) == "**x** y\n\n"
    @test to_md(h.div(h.p("a"), h.strong(" b"))) == "a\n\n**b**"
    @test to_md(h.strong(_"on click log 1")) == ""
    @test to_md(h.p("a", h.strong(h.span(" β ")), "c")) == "a **β** c\n\n"
    @test to_md(Node(:em, Dict(), Any[nothing, (" x ", nothing)])) == "*x* "
    # Splitting text across many children must not repeatedly copy a growing prefix.
    spaced(n) = h.p("a", h.em(fill(" ", n), "b", fill(" ", n)), "c")
    small, large = spaced(2000), spaced(4000)
    for (n, x) in ((2000, small), (4000, large))
        @test to_md(x) == "a" * " "^n * "*b*" * " "^n * "c\n\n"
    end
    @test (@allocated to_md(large)) < 3 * (@allocated to_md(small))
    node = h.strong("Label: ")
    to_md(node)
    @test HTMX.children(node) == ["Label: "]

    @test to_md(h.pre(h.code("x = ", h.strong("y"), h.em(" z"), h.span(h.code("w"))))) ==
        "```\nx = y zw\n```\n"
end

"""
A code span's delimiter is longer than the backtick runs in its content, also
where a hard break closes and reopens the span.
"""
@testitem "markdown - code spans hold backticks" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.code("plain")) == "`plain`"
    @test to_md(h.code("run(`ls`)")) == "`` run(`ls`) ``"
    @test to_md(h.code("`x`")) == "`` `x` ``"
    @test to_md(h.code(h.span("a``b"), "`c")) == "``` a``b`c ```"
    @test to_md(h.code("a`", h.br(), "b")) == "`` a` ``\\\n`` b ``"
    @test to_md(h.code("a`", "`b")) == to_md(h.code("a``b"))
    @test to_md(h.code(_"log x")) == ""
    @test to_md(h.code(h.span("a`"), _"log x", h.span("`b"))) == to_md(h.code("a``b"))
    @test to_md(h.code("a`", h.br(), "`b")) == "`` a` ``\\\n`` `b ``"
    @test to_md(h.code(h.strong("a", h.br(), "b"))) == "`**a`\\\n`b**`"
    @test to_md(h.code(h.span("a", h.br(), "b"; lang="en"))) == "`[a`\\\n`b]{lang=\"en\"}`"
    @test to_md(h.code("a\\\nb")) == "`a\\\nb`"
    struct Ticks
        calls::Ref{Int}
    end
    function Base.show(io::IO, ::MIME"text/markdown", value::Ticks)
        value.calls[] += 1
        print(io, "``b")
    end
    calls = Ref(0)
    @test to_md(h.code("a`", Ticks(calls))) == to_md(h.code("a```b"))
    @test calls[] == 1
    @test to_md(h.p("a", h.br(), h.code("b"))) == "a\\\n`b`\n\n"
end

"""
A blank or an unpaired parenthesis would end a link or image destination, so
those are percent-encoded. Any other destination is written as it is.
"""
@testitem "markdown - destinations stay in one piece" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.a("x"; href="/s?q=a b")) == "[x](/s?q=a%20b)"
    @test to_md(h.a("x"; href="/f(1")) == "[x](/f%281)"
    @test to_md(h.a("x"; href="/a)b(")) == "[x](/a%29b%28)"
    @test to_md(h.a("x"; href="/a\n b")) == "[x](/a%20b)"
    @test to_md(h.img(src="/a b.png")) == "![](/a%20b.png)"
    for url in ("/x", "https://e.org/a_(b)", "/s?q=a%20b&c=ü", "#t(1)")
        @test to_md(h.a("x"; href=url)) == "[x]($url)"
    end
end

"""
Inline formatting tags (`strong`/`b`, `em`/`i`, `code`, `a`) render to their
Markdown equivalents.
"""
@testitem "markdown - inline formatting" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.strong("bold")) == "**bold**"
    @test to_md(h.b("bold")) == "**bold**"
    @test to_md(h.em("it")) == "*it*"
    @test to_md(h.i("it")) == "*it*"
    @test to_md(h.code("x = 1")) == "`x = 1`"
    @test to_md(h.a(href="http://ex.com")("link")) == "[link](http://ex.com)"
end

"""
A paragraph preserves inline formatting of its children and terminates with a
blank line.
"""
@testitem "markdown - paragraph keeps inline formatting" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    p = h.p("hello ", h.strong("world"), " and ", h.code("y"))
    @test to_md(p) == "hello **world** and `y`\n\n"
end

"""
A `br` is a Markdown hard line break, a `\\` ending the line, which Pandoc,
CommonMark/GFM and Julia `Markdown` all read as a line break (a bare newline
is a soft break, which they join with a space). It is written with the content
after it: a `br` that ends its paragraph or block shows nothing in HTML and
writes nothing, an inline closer (`**`, `](…)`) stays on the broken line, a
code span is closed around the break, and in a heading, which is one line, it
is a space. `md_to_node` reads the break back as a `br`.
"""
@testitem "markdown - br is a hard line break" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.p("Zeile eins", h.br(), "Zeile zwei")) == "Zeile eins\\\nZeile zwei\n\n"
    @test to_md(h.p("a", h.br(), h.br(), "b")) == "a\\\n\\\nb\n\n"
    @test to_md(h.p(h.br(), "a")) == "\\\na\n\n"
    @test to_md(h.div("a", h.br(), "b")) == "a\\\nb"
    @test to_md(h.ul(h.li("a", h.br(), "b"), h.li("c"))) == "- a\\\n  b\n- c\n"
    @test to_md(h.blockquote("a", h.br(), "b")) == "> a\\\n> b\n\n"
    @test to_md(h.p("a", h.br(), "\nb")) == "a\\\nb\n\n"
    # a break that ends its paragraph, item or block writes nothing
    @test to_md(h.p("l1", h.br(), "l2", h.br())) == "l1\\\nl2\n\n"
    @test to_md(h.ul(h.li("a", h.br()), h.li("b"))) == "- a\n- b\n"
    @test to_md(h.div(h.div("a", h.br()), "b")) == "a\n\nb"
    @test to_md(h.div("a", h.br(), h.p("b"))) == "a\n\nb\n\n"
    @test to_md(h.span("a", h.br())) == "a"
    # inline closers stay on the broken line; a code span closes around it
    @test to_md(h.p(h.strong("a", h.br(), "b"))) == "**a\\\nb**\n\n"
    @test to_md(h.p(h.strong("a", h.br()), "b")) == "**a**\\\nb\n\n"
    @test to_md(h.p(h.em("a", h.br()), "b")) == "*a*\\\nb\n\n"
    @test to_md(h.p(h.a("a", h.br(); href="/x"), "b")) == "[a](/x)\\\nb\n\n"
    @test to_md(h.p(h.code("a", h.br(), "b"))) == "`a`\\\n`b`\n\n"
    @test to_md(h.p("a", h.span("x", h.br(); lang="en"), "b")) == "a[x]{lang=\"en\"}\\\nb\n\n"
    # a heading is one line
    @test to_md(h.h2("a", h.br(), "b")) == "## a b\n"
    @test to_md(h.title("a", h.br(), "b")) == "# a b\n"
    @test to_md(h.header("a", h.br(), "b")) == "### a b\n"
    @test to_md(h.div(h.h2("a", h.br(); id="t"), h.a("x"; href="#t"))) == "## a {#t}\n[x](#t)"
    # a <pre> body keeps it verbatim
    @test to_md(h.pre(h.code("x", h.br(), "y"))) == "```\nx\ny\n```\n"
    # read back
    @test html(md_to_node("Zeile eins\\\nZeile zwei")) == "<div><p>Zeile eins<br>Zeile zwei</p></div>"
    for n in (h.p("a", h.br(), "b"), h.p("a", h.br(), h.br(), "b"))
        @test to_md(md_to_node(to_md(n))) == to_md(n)
    end
end

"""
Heading tags render with the matching number of `#` markers and keep inline
formatting of their children.
"""
@testitem "markdown - heading keeps inline formatting" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.h1("Top")) == "# Top\n"
    @test to_md(h.h2("Title ", h.em("x"))) == "## Title *x*\n"
end

"""
A list item renders as a `- ` bullet and keeps inline formatting of its
children.
"""
@testitem "markdown - list item keeps inline formatting" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.li("item ", h.strong("bold"))) == "- item **bold**\n"
end

"""
A `pre > code` block emits a fenced Markdown block using the `language-*` class
for the fence info string, without the inline-`code` backtick handler firing.
"""
@testitem "markdown - pre emits fenced block without stray backticks" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    out = to_md(h.pre(h.code(class="language-julia", "x = 1\ny = 2")))
    @test out == "```julia\nx = 1\ny = 2\n```\n"
    # The inline <code> handler must NOT fire inside <pre>.
    @test !occursin("`x = 1`", out)
end

"""
A `pre` block whose verbatim body itself contains a fenced code block must use
an outer fence longer than any backtick run inside (CommonMark rule), so the
body survives as one code block instead of closing early with a stray fence.
"""
@testitem "markdown - pre lengthens fence around inner fenced block" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    body = "intro line\n```julia\nx = 1\n```\ntrailing line"
    out = to_md(h.pre(h.code(body)))
    lines = split(out, '\n')
    @test lines[1] == "````"
    @test lines[end-1] == "````"
    @test count(==("````"), lines) == 2
    @test "```julia" in lines
    @test "```" in lines

    # The language info string rides the lengthened fence.
    out_lang = to_md(h.pre(h.code(class="language-julia", body)))
    @test split(out_lang, '\n')[1] == "````julia"

    # Longer inner runs push the fence further: N+1 backticks where N is longest.
    out2 = to_md(h.pre(h.code("a\n````\nb\n````\nc")))
    @test split(out2, '\n')[1] == "`````"
end

"""
Table cells preserve inline Markdown formatting when a parsed table node is
rendered back to Markdown.
"""
@testitem "markdown - table cells keep inline formatting" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    out = to_md(md_to_node("| **A** | B |\n|---|---|\n| `c` | *d* |"))
    @test occursin("| **A** | B |", out)
    @test occursin("| `c` | *d* |", out)
end

"""
Rows that sit directly under `<table>` (no `thead`/`tbody`, as browsers
accept) render like sectioned rows, in document order; `caption` and
`colgroup` contribute nothing.
"""
@testitem "markdown - table rows without sections" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.table(h.tr(h.th("a")), h.tr(h.td("1")))) == "| a |\n| --- |\n| 1 |\n\n"
    @test to_md(h.div("Total", h.table(h.tr(h.td("a"))))) == "Total\n\n| a |\n| --- |\n\n"
    @test to_md(h.table(h.caption("c"), h.colgroup(h.col()), h.thead(h.tr(h.th("a"))),
        h.tr(h.td("1")), h.tbody(h.tr(h.td("2"))))) == "| a |\n| --- |\n| 1 |\n| 2 |\n\n"
end

"""
Every table row stays one Markdown line: a `br` in a cell renders as inline
`<br>`, any other line break in the cell's content (block children,
multi-line text, a hard line break) folds into `<br>`, and `|` is escaped as
`\\|`, also inside code spans. Outside a table, `br` is a hard line break.
"""
@testitem "markdown - table cells stay on one row" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.table(h.tr(h.th("Source | files")),
        h.tr(h.td(h.strong("Alpha | registry"), h.br(), h.small("a.csv"))))) ==
        "| Source \\| files |\n| --- |\n| **Alpha \\| registry**<br>a.csv |\n\n"
    @test to_md(h.table(h.tr(h.td(h.code("p|q")), h.td("a", h.br(), h.br(), "b")))) ==
        "| `p\\|q` | a<br><br>b |\n| --- | --- |\n\n"
    @test to_md(h.table(h.tr(h.td(h.p("one"), h.p("two")), h.td("multi\nline"),
        h.td(h.ul(h.li("i"), h.li("j")))))) ==
        "| one<br>two | multi<br>line | - i<br>- j |\n| --- | --- | --- |\n\n"
    @test to_md(h.table(h.tr(h.td(h.blockquote("a", h.br(), "b"))))) == "| > a<br>> b |\n| --- |\n\n"
    @test to_md(h.p("a", h.br(), "b")) == "a\\\nb\n\n"
end

"""
A Markdown table marks each column's alignment on the rule under its header,
which stays as long as an unmarked one: Pandoc takes column widths from it. The
body cells decide when they agree, the header when they state nothing.
"""
@testitem "markdown - tables mark the alignment of their columns" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :tables] begin
    rule(t) = split(to_md(t), '\n')[2]
    column(head, cells...) = rule(h.table(h.thead(h.tr(head)), h.tbody((h.tr(c) for c in cells)...)))
    right(x) = h.td(x; align="right")
    # Each spelling HTML has, the style over the attribute.
    @test column(h.th("a"), h.td("1"; align="left")) == "| :-- |"
    @test column(h.th("a"), h.td("1"; align="CENTER")) == "| :-: |"
    @test column(h.th("a"), h.td("1"; style="color: red; Text-Align : right;")) == "| --: |"
    @test column(h.th("a"), h.td("1"; style="text-align:left", align="right")) == "| :-- |"
    # Values with no Markdown mark, and properties that only look alike.
    for cell in (h.td("1"; align="justify"), h.td("1"; style="text-align-last: right"), h.td("1"; style="x-text-align: right"))
        @test column(h.th("a"), cell) == "| --- |"
    end
    # The body decides, blank cells aside; the header when the body states nothing.
    @test column(h.th("a"; align="center"), right("1"), h.td(" "), h.td()) == "| --: |"
    @test column(h.th("a"; align="center"), h.td("1")) == "| :-: |"
    @test column(h.th("a"; align="center")) == "| :-: |"
    # Body cells that differ leave the column unmarked, whatever their order.
    for cells in ((right("1"), h.td("n/a")), (h.td("n/a"), right("1")), (right("1"), h.td("2"; align="left"), right("3")))
        @test column(h.th("a"; align="right"), cells...) == "| --- |"
    end
    # A short row, and a table without a `thead`, whose first row is the header.
    @test rule(h.table(h.tr(h.td("a"), h.td("b")), h.tr(h.td("x")), h.tr(h.td("y"), right("1")))) == "| --- | --: |"

    # On the full grid a cell over several columns states no alignment.
    grouped = h.table(
        h.thead(h.tr(h.th("Q"; rowspan=2), h.th("Time"; colspan=2, align="center")), h.tr(h.th("P"), h.th("G"))),
        h.tbody(h.tr(h.td("label"), right("1"), h.td("x"; align="center")),
            h.tr(h.td("wide"; colspan=2, align="left"), h.td("2"; align="center"))))
    @test rule(grouped) == "| --- | --: | :-: |"
    grid = HTMX.with_markdown_grid_tables(() -> to_md(grouped), true)
    @test split(grid, '\n')[5] == "+=======+==:+:=:+"
    @test allequal(textwidth.(split(strip(grid), '\n')))

    # Alignment read back from Markdown is written again.
    source = "| a | b | c |\n| :-- | --: | :-: |\n| x | 1 | y |\n\n"
    @test to_md(md_to_node(source)) == source
end

"""
A stylesheet can align cells by an attribute HTMX does not know; the reader the
caller passes reads it, and HTML's own spelling holds where it returns `nothing`.
"""
@testitem "markdown - with_markdown_cell_align reads a caller's own alignment" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :tables] begin
    number(cell) = haskey(HTMX.attrs(cell), Symbol("data-number")) ? :right : nothing
    aligned(f) = HTMX.with_markdown_cell_align(f, number)
    t = h.table(h.thead(h.tr(h.th("a"), h.th("b"))),
        h.tbody(h.tr(h.td("1"; data_number=1), h.td("x"; align="center"))))
    @test to_md(t) == "| a | b |\n| --- | :-: |\n| 1 | x |\n\n"
    @test aligned(() -> to_md(t)) == "| a | b |\n| --: | :-: |\n| 1 | x |\n\n"
    wide = h.table(h.thead(h.tr(h.th("a"; colspan=2))), h.tbody(h.tr(h.td("1"; data_number=1), h.td("x"))))
    @test aligned(() -> split(to_md(wide), '\n')[2]) == "| --: | --- |"
    @test aligned(() -> HTMX.with_markdown_cell_align(() -> to_md(t), Returns(nothing))) == to_md(t)
    @test_throws ArgumentError HTMX.with_markdown_cell_align(() -> to_md(t), Returns(:middle))
    VERSION >= v"1.11" && @test Base.ispublic(HTMX, :with_markdown_cell_align)
end

"""
A table that a pipe table cannot hold (a header of several rows, a `colspan`
or `rowspan`, a row wider than the header) keeps every cell in its column:
by default one pipe table on the full grid, each column headed by the header
cells over it joined with " / ", the positions a body cell spans left empty;
inside `with_markdown_grid_tables(f, true)` a Pandoc grid table with the
header rows and spans of the HTML. A table a pipe table holds is unchanged
either way.
"""
@testitem "markdown - tables with a multi-row header or spanned cells keep every cell" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :tables] begin
    grid(f) = HTMX.with_markdown_grid_tables(f, true)
    both(t) = (to_md(t), grid(() -> to_md(t)))
    grouped = h.table(
        h.thead(h.tr(h.th("Group A"; colspan="2"), h.th("Group B"; colspan="2")),
            h.tr([h.th("C$i") for i in 1:4]...)),
        h.tbody(h.tr([h.td("v$i") for i in 1:4]...)))
    gflat, gbox = both(grouped)
    @test gflat == "| Group A / C1 | Group A / C2 | Group B / C3 | Group B / C4 |\n" *
        "| --- | --- | --- | --- |\n| v1 | v2 | v3 | v4 |\n\n"
    @test gbox == "+----+----+----+----+\n| Group A | Group B |\n+----+----+----+----+\n" *
        "| C1 | C2 | C3 | C4 |\n+====+====+====+====+\n| v1 | v2 | v3 | v4 |\n+----+----+----+----+\n\n"
    # body spans: the value stays in its first column, the rest are empty
    @test both(h.table(h.thead(h.tr(h.th("C1"), h.th("C2"), h.th("C3"))),
        h.tbody(h.tr(h.td("wide"; colspan=2), h.td("x"))))) ==
        ("| C1 | C2 | C3 |\n| --- | --- | --- |\n| wide |  | x |\n\n",
         "+----+----+----+\n| C1 | C2 | C3 |\n+====+====+====+\n| wide    | x  |\n+----+----+----+\n\n")
    @test both(h.table(h.thead(h.tr(h.th("C1"), h.th("C2"))),
        h.tbody(h.tr(h.td("tall"; rowspan="2"), h.td("b1")), h.tr(h.td("b2"))))) ==
        ("| C1 | C2 |\n| --- | --- |\n| tall | b1 |\n|  | b2 |\n\n",
         "+------+----+\n| C1   | C2 |\n+======+====+\n| tall | b1 |\n|      +----+\n|      | b2 |\n+------+----+\n\n")
    # a row wider than the header widens the grid
    @test to_md(h.table(h.thead(h.tr(h.th("A"))), h.tbody(h.tr(h.td("a"), h.td("extra"))))) ==
        "| A |  |\n| --- | --- |\n| a | extra |\n\n"
    # a header cell over both header rows counts once; its anchor goes in its first column
    linked = h.div(h.a("g"; href="#g"), h.table(
        h.thead(h.tr(h.th("Station"; rowspan=2), h.th("Größe"; colspan=2, id="g")),
            h.tr(h.th("50%"), h.th("95%"))),
        h.tbody(h.tr(h.td("A"), h.td("-"), h.td("1. Liga")))))
    flat, boxed = both(linked)
    @test flat == "[g](#g)\n\n| Station | []{#g}Größe / 50% | Größe / 95% |\n| --- | --- | --- |\n" *
        "| A | - | 1. Liga |\n\n"
    # a grid cell is a block in Pandoc, so a list marker is escaped; widths count display width
    @test boxed == "[g](#g)\n\n+---------+-----+----------+\n| Station | []{#g}Größe    |\n" *
        "|         +-----+----------+\n|         | 50% | 95%      |\n+=========+=====+==========+\n" *
        "| A       | \\-  | 1\\. Liga |\n+---------+-----+----------+\n\n"
    # a table with no body ends in its header rule
    @test grid(() -> to_md(h.table(h.thead(h.tr(h.th("G"; colspan=2)), h.tr(h.th("a"), h.th("b")))))) ==
        "+---+---+\n| G     |\n+---+---+\n| a | b |\n+===+===+\n\n"
    # a row span stops at the end of its section; rowspan="0" runs to it
    @test to_md(h.table(h.thead(h.tr(h.th("A"), h.th("B"))),
        h.tbody(h.tr(h.td("t"; rowspan="0"), h.td("1")), h.tr(h.td("2"))),
        h.tbody(h.tr(h.td("u"), h.td("3"))))) ==
        "| A | B |\n| --- | --- |\n| t | 1 |\n|  | 2 |\n| u | 3 |\n\n"
    # `<thead>` rows head the table wherever the section sits
    @test to_md(h.table(h.tbody(h.tr(h.td("1"))), h.thead(h.tr(h.th("A"))))) == "| A |\n| --- |\n| 1 |\n\n"
    # the default pipe table reads back with its colspan
    back = md_to_node(to_md(h.table(h.thead(h.tr(h.th("a"), h.th("b"), h.th("c"))),
        h.tbody(h.tr(h.td("w"; colspan=2), h.td("x"))))))
    cells = HTMX.children(only(HTMX.children(last(HTMX.children(only(HTMX.children(back)))))))
    @test HTMX.attrs(cells[1])[:colspan] == "2"
    # a table a pipe table holds is written as before, with the switch on or off
    simple = h.table(h.thead(h.tr(h.th("a"), h.th("b"))), h.tbody(h.tr(h.td("1"), h.td("2")), h.tr(h.td("3"))))
    old = "| a | b |\n| --- | --- |\n| 1 | 2 |\n| 3 |\n\n"
    @test both(simple) == (old, old)
    # the switch is a scoped value: off by default, seen by a fresh render, nested off again
    struct Fresh; n::HTMX.Node; end
    Base.show(io::IO, m::MIME"text/markdown", x::Fresh) = print(io, sprint(show, m, x.n))
    @test HTMX.markdown_grid_tables() === false
    @test grid(HTMX.markdown_grid_tables) === true
    @test grid(() -> to_md(h.div(Fresh(grouped)))) == gbox
    @test grid(() -> HTMX.with_markdown_grid_tables(() -> to_md(grouped), false)) == gflat
end

"""
A table as a figure's first child still parses as a table: a blank line
follows the opening fence, since a pipe table cannot interrupt the paragraph
that a fence line becomes where it is not a div opener (GFM).
"""
@testitem "markdown - figure keeps a leading table a block" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :semantic] begin
    @test to_md(h.figure(h.table(h.tr(h.th("a")), h.tr(h.td("1"))))) ==
        "\n\n::: {}\n\n| a |\n| --- |\n| 1 |\n\n:::\n\n"
    @test to_md(h.figure(id="fig-t")(h.table(h.tr(h.th("a"))), h.figcaption("Cap"))) ==
        "\n\n::: {#fig-t}\n\n| a |\n| --- |\n\n\nCap\n:::\n\n"
end

"""
An id-less figure still opens a Pandoc div: Pandoc opens one only on a fence
with attributes (a bare `:::` always closes), so the opener is `::: {}`. Its
caption therefore stays inside the div, and an id-less figure around
identified child figures nests instead of closing at the first child's fence.
"""
@testitem "markdown - id-less figure opens a div" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :semantic] begin
    @test to_md(h.figure(h.table(h.tr(h.th("a")), h.tr(h.td("1"))), h.figcaption("Cap"))) ==
        "\n\n::: {}\n\n| a |\n| --- |\n| 1 |\n\n\nCap\n:::\n\n"
    composite = h.figure(
        h.figure(id="fig-a")(h.img(src="/a.png", alt="A"), h.figcaption("A")),
        h.figure(id="fig-b")(h.img(src="/b.png", alt="B"), h.figcaption("B")),
        h.figcaption("Both"))
    @test to_md(composite) ==
        "\n\n::: {}\n\n\n\n::: {#fig-a}\n\n![](/a.png){alt=\"A\"}\n\nA\n:::\n\n\n\n\n" *
        "::: {#fig-b}\n\n![](/b.png){alt=\"B\"}\n\nB\n:::\n\n\nBoth\n:::\n\n"
end

"""
`md_to_node` parsing followed by Markdown rendering round-trips inline
formatting (bold, code, link).
"""
@testitem "markdown - md_to_node round-trips inline formatting" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    rt = "**bold** and `code` and [link](http://x)"
    @test strip(to_md(md_to_node(rt))) == rt
end

"""
Markdown images retain their source and alternate text as image attributes,
including inside links and formatted paragraphs. HTML escapes both attributes.
"""
@testitem "md_to_node - images retain source and alternate text" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :parser, :escaping] begin
    import Markdown
    image = Markdown.Image("/plot?a=1&b=\"<x>\"", "A & <B> \"quote\" 'apostrophe'")
    node = md_to_node(image)
    @test node isa Node
    @test HTMX.tag(node) === :img
    @test HTMX.attrs(node) == Dict(:src => image.url, :alt => image.alt)
    @test isempty(HTMX.children(node))
    @test html(node) ==
        "<img src=\"/plot?a=1&amp;b=&quot;&lt;x&gt;&quot;\" alt=\"A &amp; &lt;B&gt; &quot;quote&quot; &#39;apostrophe&#39;\">"
    @test html(md_to_node("before ![plot](/plot.png) after")) ==
        "<div><p>before <img src=\"/plot.png\" alt=\"plot\"> after</p></div>"
    @test html(md_to_node("[![plot](/plot.png)](/full)")) ==
        "<div><p><a href=\"/full\"><img src=\"/plot.png\" alt=\"plot\"></a></p></div>"
    @test html(md_to_node("![](/plot.png)")) ==
        "<div><p><img src=\"/plot.png\" alt=\"\"></p></div>"
end

"""
An ordered Markdown list preserves its starting number through AST conversion
and re-rendering. Default and unordered lists retain their previous HTML.
"""
@testitem "md_to_node - ordered lists preserve their starting number" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :parser] begin
    import Markdown
    for start in (0, 1, 3, 999_999_999)
        ast = Markdown.parse("$start. first")
        before = repr(ast)
        node = md_to_node(ast)
        list = only(HTMX.children(node))
        @test HTMX.tag(list) === :ol
        @test get(HTMX.attrs(list), :start, "1") == string(start)
        @test only(Markdown.parse(to_md(node)).content).ordered == start
        @test repr(ast) == before
    end
    @test html(md_to_node("1. first")) == "<div><ol><li><p>first</p></li></ol></div>"
    @test html(md_to_node("- first")) == "<div><ul><li><p>first</p></li></ul></div>"
    @test html(md_to_node("3. first\n4. second")) ==
        "<div><ol start=\"3\"><li><p>first</p></li><li><p>second</p></li></ol></div>"
    # Nested lists carry their own starts, independently of the outer one.
    ast = Markdown.parse("3. outer\n\n    7. inner")
    outer = only(HTMX.children(md_to_node(ast)))
    inner = last(HTMX.children(only(HTMX.children(outer))))
    @test HTMX.attrs(outer)[:start] == "3"
    @test HTMX.tag(inner) === :ol
    @test HTMX.attrs(inner)[:start] == "7"
end

"""
GFM task-list markers become disabled checkbox inputs. Checked markers accept
both lowercase and uppercase `x`, while unchecked items omit `checked`.
"""
@testitem "md_to_node - task lists" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :parser] begin
    node = md_to_node("- [ ] pending\n- [x] done\n- [X] loud")
    list = only(HTMX.children(node))
    items = HTMX.children(list)
    inputs = [first(HTMX.children(item)) for item in items]

    @test HTMX.tag(list) === :ul
    @test length(items) == 3
    @test all(input -> HTMX.tag(input) === :input, inputs)
    @test all(input -> HTMX.attrs(input)[:disabled] == "true", inputs)
    @test !haskey(HTMX.attrs(inputs[1]), :checked)
    @test HTMX.attrs(inputs[2])[:checked] == "true"
    @test HTMX.attrs(inputs[3])[:checked] == "true"
    @test occursin("> pending</li>", html(node))
end

"""
Empty cells extend the preceding filled cell. Headers and body cells retain the
alignment of their first source column, including after a span.
"""
@testitem "md_to_node - table spans and alignment" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :parser, :tables] begin
    node = md_to_node(
        "| A | Group | | D |\n" *
        "|:---|:---:|:---|---:|\n" *
        "| | **two** | | `four` |",
    )
    table = only(HTMX.children(node))
    thead, tbody = HTMX.children(table)
    headers = HTMX.children(only(HTMX.children(thead)))
    cells = HTMX.children(only(HTMX.children(tbody)))

    @test isempty(HTMX.attrs(table))
    for row in (headers, cells)
        @test length(row) == 3
        @test HTMX.attrs(row[1]) == Dict(:align => "left")
        @test HTMX.attrs(row[2]) == Dict(:align => "center", :colspan => "2")
        @test HTMX.attrs(row[3]) == Dict(:align => "right")
    end
    @test isempty(HTMX.children(cells[1]))
    @test HTMX.tag(only(HTMX.children(cells[2]))) === :strong
    @test HTMX.tag(only(HTMX.children(cells[3]))) === :code
end

"""
Every leading blank keeps its column. Check all 124 blank/filled patterns of
widths two through six as both header and body, including entirely blank rows.
"""
@testitem "md_to_node - leading blanks keep their columns" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :parser, :tables] begin
    align = ["left", "right", "center", "left", "right", "center"]
    rules = [":---", "---:", ":---:", ":---", "---:", ":---:"]
    pipe_row(values) = "| " * join(values, " | ") * " |"
    for width in 2:6, mask in 0:(2^width - 1)
        values = [iszero(mask & (1 << (i - 1))) ? "" : string(i) for i in 1:width]
        row = pipe_row(values)
        table = only(HTMX.children(md_to_node(join([row, pipe_row(rules[1:width]), row], "\n"))))
        # A filled cell spans up to the next filled column or the end of the row.
        filled = findall(!isempty, values)
        starts = isempty(filled) ? collect(1:width) : vcat(1:(first(filled) - 1), filled)
        spans = diff(vcat(starts, width + 1))
        expected = [(values[i], align[i], span == 1 ? nothing : string(span))
                    for (i, span) in zip(starts, spans)]
        sections = HTMX.children(table)
        @test [HTMX.tag(s) for s in sections] == [:thead, :tbody]
        for (section, cell_tag) in zip(sections, (:th, :td))
            cells = HTMX.children(only(HTMX.children(section)))
            @test all(c -> HTMX.tag(c) === cell_tag, cells)
            @test [(join(HTMX.children(c)), HTMX.attrs(c)[:align],
                    get(HTMX.attrs(c), :colspan, nothing)) for c in cells] == expected
        end
    end
end

"""
Full-width rows remain ordinary rows in source order. The same content
survives HTML, Markdown and HXML rendering.
"""
@testitem "md_to_node - full-width rows in every projection" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :parser, :tables] begin
    node = md_to_node(
        "| Name | Value | Status |\n" *
        "|:---|---:|:---:|\n" *
        "| Alpha | 2 | Ready |\n" *
        "| | | |\n" *
        "| First note |||\n" *
        "| Second note |||",
    )
    table = only(HTMX.children(node))
    rows = HTMX.children(HTMX.children(table)[2])
    @test length(rows) == 4
    @test all(row -> isempty(HTMX.attrs(row)), rows)
    @test html(rows[2]) == "<tr><td align=\"left\"></td><td align=\"right\"></td><td align=\"center\"></td></tr>"
    @test hxml(rows[2]) == "<view style=\"tr\">" * repeat("<view style=\"td\"></view>", 3) * "</view>"
    @test occursin("|  |  |  |\n| First note |  |  |", to_md(node))
    for row in rows[3:end]
        @test HTMX.attrs(only(HTMX.children(row)))[:colspan] == "3"
    end
    for render in (html, to_md, hxml)
        @test occursin(r"Alpha.*First note.*Second note"s, render(node))
    end
end

"""
Semantic HTML blocks preserve their agent-readable Markdown conventions:
figures use Quarto fences, details write their summary as a bold label before
the body, and blockquotes prefix every line.
"""
@testitem "markdown - figure details and blockquote" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :semantic] begin
    figure = h.figure(id="fig-main")(
        h.img(src="/a.png", alt="A"),
        h.figcaption("Caption"),
    )
    @test to_md(figure) ==
        "\n\n::: {#fig-main}\n\n![](/a.png){alt=\"A\"}\n\nCaption\n:::\n\n"

    details = h.details(h.summary("Toggle"), h.p("Visible ", h.strong("content")))
    @test to_md(details) == "**Toggle**\n\nVisible **content**\n\n"

    blockquote = h.blockquote(h.p("A ", h.strong("B")), h.p("C"))
    @test to_md(blockquote) == "> A **B**\n> \n> C\n\n"
end

"""
Markdown math keeps its inline or block context in paragraphs, formatting,
headings, links, tables, list items, and blockquotes. A standalone LaTeX AST
retains its display behavior.
"""
@testitem "md_to_node - inline and display math" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :parser, :math] begin
    import Markdown

    source = "Inline \$x_i\$ stays inside prose.\n\n```math\nx_i=1\n```"
    expected = raw"<div><p>Inline \(x_i\) stays inside prose.</p>$$x_i=1$$</div>"
    @test html(md_to_node(source)) == expected
    @test html(md_to_node(Markdown.parse(source))) == expected
    @test html(md_to_node(raw"Inline ``x_i`` stays inside prose.")) ==
        raw"<div><p>Inline \(x_i\) stays inside prose.</p></div>"
    @test html(md_to_node(raw"*Inline $x_i$.*")) ==
        raw"<div><p><em>Inline \(x_i\).</em></p></div>"
    @test html(md_to_node(raw"**Inline $x_i$.**")) ==
        raw"<div><p><strong>Inline \(x_i\).</strong></p></div>"
    @test html(md_to_node(raw"**Outer *$x_i$* text**")) ==
        raw"<div><p><strong>Outer <em>\(x_i\)</em> text</strong></p></div>"
    @test html(md_to_node(raw"[$x_i$](https://example.com)")) ==
        "<div><p><a href=\"https://example.com\">\\(x_i\\)</a></p></div>"
    for level in 1:6
        @test html(md_to_node(repeat("#", level) * raw" Header $x_i$")) ==
            "<div><h$level>Header \\(x_i\\)</h$level></div>"
    end
    table = html(md_to_node("| \$a\$ | B |\n|---|---|\n| *\$x_i\$* | c |"))
    @test occursin(raw">\(a\)</th>", table)
    @test occursin(raw"><em>\(x_i\)</em></td>", table)
    @test !occursin(raw"$$", table)
    @test html(md_to_node(raw"- Inline $x_i$")) ==
        raw"<div><ul><li><p>Inline \(x_i\)</p></li></ul></div>"
    @test html(md_to_node(raw"- [ ] Inline $x_i$")) ==
        "<div><ul><li><input type=\"checkbox\" disabled=\"true\"> Inline \\(x_i\\)</li></ul></div>"
    @test html(md_to_node(raw"> Inline $x_i$")) ==
        raw"<div><blockquote><p>Inline \(x_i\)</p></blockquote></div>"
    @test html(md_to_node("> ```math\n> x_i=1\n> ```")) ==
        raw"<div><blockquote>$$x_i=1$$</blockquote></div>"
    @test html(md_to_node("- ```math\n  x_i=1\n  ```")) ==
        raw"<div><ul><li>$$x_i=1$$</li></ul></div>"
    @test md_to_node(Markdown.LaTeX("x_i=1")) == raw"$$x_i=1$$"
end

"""
Inline and display formulas use ordinary text children, preserving exactly-once
HTML escaping for ampersands, quotes, apostrophes, and angle brackets.
"""
@testitem "md_to_node - math escaping" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :parser, :math, :escaping] begin
    payload = "<x attr=\"v\"> & 'quoted'"
    escaped = "&lt;x attr=&quot;v&quot;&gt; &amp; &#39;quoted&#39;"
    @test html(md_to_node("Inline \$$payload\$ prose.")) ==
        "<div><p>Inline \\($escaped\\) prose.</p></div>"
    @test html(md_to_node("```math\n$payload\n```")) ==
        "<div>\$\$$escaped\$\$</div>"
end

"""
Code gets its inline/block meaning from its container, not its language label.
Unlabelled fenced and indented blocks retain whitespace and block structure,
including inside lists and blockquotes. Inline containers never introduce a pre.
"""
@testitem "md_to_node - code follows inline and block context" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :parser, :escaping] begin
    import Markdown

    payload = "<x> & 'quoted'\n  indented"
    escaped = "&lt;x&gt; &amp; &#39;quoted&#39;\n  indented"
    block(class="") = "<pre><code$class>$escaped</code></pre>"
    labelled(language) = block(" class=\"language-$language\"")
    for (source, block_html) in (
            "```\n$payload\n```" => block(),
            "    " * replace(payload, "\n" => "\n    ") => block(),
            "```julia\n$payload\n```" => labelled("julia"),
            "```unfamiliar-language\n$payload\n```" => labelled("unfamiliar-language"),
            "```jldoctest name; output = false\n$payload\n```" => labelled("jldoctest"))
        ast = Markdown.parse(source)
        before = deepcopy(ast)
        @test only(ast.content) isa Markdown.Code
        @test only(ast.content).code == payload
        @test html(md_to_node(source)) == "<div>$block_html</div>"
        @test html(md_to_node(ast)) == "<div>$block_html</div>"
        roundtrip = only(Markdown.parse(to_md(md_to_node(ast))).content)
        @test roundtrip isa Markdown.Code
        @test roundtrip.code == payload
        @test html(md_to_node(roundtrip)) == block_html
        @test repr(ast) == repr(before)
    end

    @test html(md_to_node("> ```\n> x\n> ```")) ==
        "<div><blockquote><pre><code>x</code></pre></blockquote></div>"
    @test html(md_to_node("- ```\n  x\n  ```")) ==
        "<div><ul><li><pre><code>x</code></pre></li></ul></div>"
    @test html(md_to_node("- [ ] `inline`\n\n  ```\n  block\n  ```")) ==
        "<div><ul><li><input type=\"checkbox\" disabled=\"true\"> <code>inline</code>" *
        "<pre><code>block</code></pre></li></ul></div>"
    for (source, expected) in (
        ("`x`", "<p><code>x</code></p>"),
        ("**`x`**", "<p><strong><code>x</code></strong></p>"),
        ("*`x`*", "<p><em><code>x</code></em></p>"),
        ("[`x`](/code)", "<p><a href=\"/code\"><code>x</code></a></p>"),
        ("- `x`", "<ul><li><p><code>x</code></p></li></ul>"),
        ("> `x`", "<blockquote><p><code>x</code></p></blockquote>"))
        @test html(md_to_node(source)) == "<div>$expected</div>"
    end
    for level in 1:6
        @test html(md_to_node(repeat("#", level) * " `x`")) ==
            "<div><h$level><code>x</code></h$level></div>"
    end
    table = html(md_to_node("| `head` | B |\n|---|---|\n| `cell` | c |"))
    @test occursin("><code>head</code></th>", table)
    @test occursin("><code>cell</code></td>", table)
    @test !occursin("<pre>", table)

    # Reuse the very same AST leaf in either context; neither conversion mutates it.
    for language in ("", "julia", "unfamiliar-language")
        code = Markdown.Code(language, payload)
        @test html(md_to_node(code)) == (isempty(language) ? block() : labelled(language))
        @test html(md_to_node(Markdown.Paragraph(Any[code]))) == "<p><code>$escaped</code></p>"
        @test code.language == language
        @test code.code == payload
    end
end

"""
Inline and fenced Markdown code is escaped exactly once before becoming HTML,
covering ampersands, quotes, apostrophes, and angle brackets.
"""
@testitem "md_to_node - code escaping" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :parser, :escaping] begin
    payload = "<x attr=\"v\"> & 'quoted'"
    escaped = "&lt;x attr=&quot;v&quot;&gt; &amp; &#39;quoted&#39;"

    @test html(md_to_node("`$payload`")) ==
        "<div><p><code>$escaped</code></p></div>"
    @test html(md_to_node("```html\n$payload\n```")) ==
        "<div><pre><code class=\"language-html\">$escaped</code></pre></div>"
end

"""
Admonitions and footnotes have the structure of Markdown.jl's own HTML, so its
styles and links apply, and their content is converted like any other.
"""
@testitem "md_to_node - admonitions and footnotes" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :parser, :escaping] begin
    import Markdown

    source = """
    !!! warning "Mind <this>"
        Body *text*

        - item

    See [^1].

    [^1]: The `note`.
    """
    ast = Markdown.parse(source)
    @test html(md_to_node(ast)) == "<div>" *
        "<div class=\"admonition warning\"><p class=\"admonition-title\">Mind &lt;this&gt;</p>" *
        "<p>Body <em>text</em></p><ul><li><p>item</p></li></ul></div>" *
        "<p>See <a href=\"#footnote-1\" class=\"footnote\">[1]</a>.</p>" *
        "<div class=\"footnote\" id=\"footnote-1\"><p class=\"footnote-title\">1</p>" *
        "<p>The <code>note</code>.</p></div></div>"
    # Markdown.jl writes the title without escaping it and, from Julia 1.14 on, a
    # tight list item without a paragraph
    normal(x) = replace(replace(x, "\n" => ""), r"^<div[^>]*>" => "<div>",
        "&lt;this&gt;" => "<this>", "<li><p>item</p></li>" => "<li>item</li>")
    @test normal(html(md_to_node(ast))) == normal(repr("text/html", ast))
    # the footnote is the target its reference links to in Markdown, too
    markdown = to_md(md_to_node(ast))
    @test occursin("[[1]](#footnote-1)", markdown) && occursin("::: {#footnote-1}", markdown)
end

"""
An inline-only `header` renders as a level-3 heading and `title` as a level-1
heading, both keeping inline formatting.
"""
@testitem "markdown - header and title" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.header("Section")) == "### Section\n"
    @test to_md(h.header(h.strong("Power"))) == "### **Power**\n"
    @test to_md(h.title("Page ", h.code("Title"))) == "# Page `Title`\n"
end

"""
A `header` holding its own blocks renders them unprefixed, each on its own
line: a page header with a nav link and an `h1` projects as a paragraph and a
real level-1 heading, not one `### ` line containing a literal `#`.
"""
@testitem "markdown - header with blocks renders them unprefixed" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    page = h.main(
        h.header(h.nav(class="sqkm-nav")(h.a(href="/")("Landesübersicht Schleswig-Holstein")),
                 h.h1("Einrichtung Kita-01")),
        h.section(h.h2("Beschwerden"), h.p("Text")),
    )
    @test to_md(page) ==
        "[Landesübersicht Schleswig-Holstein](/)\n\n# Einrichtung Kita-01\n" *
        "\n---\n\n## Beschwerden\nText\n\n\n"
    @test to_md(h.header(h.h2("Recording done"))) == "## Recording done\n"
    @test to_md(h.header(h.small("kind"), h.h2("label"), h.code("id"))) ==
        "kind\n\n## label\n`id`\n"
    @test to_md(h.header(h.p(h.strong("Configure")), h.button("x"))) ==
        "**Configure**\n\n"
end

"""
A block element inside a transparent container starts on its own line: inline
text before it is closed as a paragraph, so headings, rules, fences and quotes
are never glued onto the preceding text (and text before a rule never becomes a
setext heading). A block directly after a list marker or inline opener stays
where it was.
"""
@testitem "markdown - blocks start on their own line" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.div(h.div(h.a(href="/")("x")), h.h1("y"))) == "[x](/)\n\n# y\n"
    @test to_md(h.div("lead", h.h2("y"), "tail", h.ul(h.li("a")))) ==
        "lead\n\n## y\ntail\n\n- a\n"
    @test to_md(h.div("text", h.hr(), "after")) == "text\n\n---\nafter"
    @test to_md(h.div("intro", h.section(h.p("x")))) == "intro\n\n---\n\nx\n\n\n"
    @test to_md(h.div("see", h.pre(h.code("x=1")))) == "see\n\n```\nx=1\n```\n"
    @test to_md(h.blockquote("a", h.h1("b"))) == "> a\n> \n> # b\n\n"
    @test to_md(h.ul(h.li(h.p("a")), h.li(h.p("b")))) == "- a\n\n- b\n\n"
    @test to_md(h.div("see", h.figure(h.img(src="/a.png", alt="A")))) ==
        "see\n\n::: {}\n\n![](/a.png){alt=\"A\"}\n:::\n\n"
end

"""
Content after a list item starts after a blank line, so it is not read as lazy
continuation of the last item; consecutive items stay a tight list.
"""
@testitem "markdown - content after a list item starts a new block" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.div(h.ul(h.li("a"), h.li("b")), "tail")) == "- a\n- b\n\ntail"
    @test to_md(h.div(h.ul(h.li("a")), h.p("p"))) == "- a\n\np\n\n"
    @test to_md(h.div(h.ul(h.li("a")), h.h2("b"))) == "- a\n\n## b\n"
    # whitespace-only text between items keeps them one list, and indents neither
    @test to_md(h.ul(h.li("a"), " ", h.li("b"))) == "- a\n- b\n"
end

"""
Text of only blanks (spaces, tabs) between elements is written where it
separates inline content, mid-line, and left out at the start of a line, where
Markdown would read it as indentation: a fenced div or heading after it would
not open (Pandoc reads ` ::: {.note}` as text), and four blanks would start an
indented code block. A span's content starts mid-line, so it keeps a leading
blank; a `<pre>` body and a value's own `show` keep their blanks as written,
since those are Markdown.
"""
@testitem "markdown - whitespace-only text indents no line" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    import Markdown
    struct Fence end
    Base.show(io::IO, ::MIME"text/markdown", ::Fence) = print(io, "::: {.note}\n**Label**\n:::\n\n")
    HTMX.markdown_block(::Fence) = true
    struct Raw
        s::String
    end
    Base.show(io::IO, ::MIME"text/markdown", x::Raw) = print(io, x.s)

    # at the start of a line: left out
    @test to_md(h.div(h.p("Prose."), " ", Fence())) == "Prose.\n\n::: {.note}\n**Label**\n:::\n\n"
    @test to_md(h.div(h.div(h.p("Prose.")), h.div(" "), Fence())) == "Prose.\n\n::: {.note}\n**Label**\n:::\n\n"
    @test to_md(h.div(h.p("Prose."), " ", h.h2("Heading"))) == "Prose.\n\n## Heading\n"
    @test to_md(h.div(h.p("Prose."), "    ", h.p("After."))) == "Prose.\n\nAfter.\n\n"
    @test to_md(h.div(h.p("Prose."), "\t", h.p("After."))) == "Prose.\n\nAfter.\n\n"
    @test to_md(h.ul(h.li("a"), "    ", h.li("b"))) == "- a\n- b\n"
    @test to_md(h.div(" ", h.h2("H"))) == "## H\n"
    @test to_md(h.div([h.p("x"), " ", h.h2("H")])) == "x\n\n## H\n"
    @test to_md(h.blockquote(h.p("a"), "    ", h.p("b"))) == "> a\n> \n> b\n\n"

    # mid-line: a separator
    @test to_md(h.p(h.span("a"), " ", h.span("b"))) == "a b\n\n"
    @test to_md(h.p(h.strong("a"), " ", h.em("b"))) == "**a** *b*\n\n"
    @test to_md(h.p("a", h.br(), " ", "b")) == "a \\\nb\n\n"
    @test to_md(h.p("a", h.span(" ", "b"; lang="en"))) == "a[ b]{lang=\"en\"}\n\n"

    # verbatim, and a value's own `show`: written as they are
    @test to_md(h.pre(h.code(h.span("x"), "\n", h.span("    "), h.span("y")))) == "```\nx\n    y\n```\n"
    @test to_md(h.div(h.p("Prose."), Raw("- a\n"), Raw("  "), Raw("- b\n"))) == "Prose.\n\n- a\n  - b\n"
    item = Markdown.parse("- item\n\n  continued\n")  # its `show` writes the continuation's indent alone
    @test to_md(h.div(h.p("Prose."), item)) == "Prose.\n\n" * to_md(item)
end

"""
A block container (`div`, `nav`, `dl`, `details`, ...) is a paragraph boundary,
as in HTML: inline text before it is closed as a paragraph and content after it
starts a new one, so sibling divs no longer run together. It adds no trailing
blank line of its own, so a lone or nested container renders as before.
"""
@testitem "markdown - block containers are paragraph boundaries" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.div(h.div("one"), h.div("two"))) == "one\n\ntwo"
    @test to_md(h.div("lead", h.div("x"), "tail")) == "lead\n\nx\n\ntail"
    @test to_md(h.div(h.div(h.div("x")), h.nav("y"))) == "x\n\ny"
    @test to_md(h.div("x")) == "x"
    @test to_md(h.div("a", h.div(), "b")) == "a\n\nb"
    @test to_md(h.dl(h.dt("Term"), h.dd("Def"))) == "Term\n\nDef"
    @test to_md(h.div("x", h.details(h.summary("s"), "content"), "y")) == "x\n\n**s**\n\ncontent\n\ny"
    @test to_md([h.div("a"), h.div("b")]) == "a\n\nb"
    @test to_md(h.div(h.span("a"), h.span("b"))) == "ab"
    # a table cell folds the boundary into `<br>`
    @test to_md(h.table(h.tr(h.td(h.div("a"), h.div("b")), h.td("x", h.p("y"))))) ==
        "| a<br>b | x<br>y |\n| --- | --- |\n\n"
    # list items stay one tight list; an inline-only header keeps its label
    @test to_md(h.ul(h.li(h.div("a")), h.li(h.div("b")))) == "- a\n- b\n"
    @test to_md(h.header(h.div("Title"))) == "### Title\n"
    @test to_md(h.header(h.div("T"), h.div("sub"))) == "T\n\nsub\n"
end

"""
A `<details>` writes its first `<summary>` as its label, a bold paragraph, and
then its whole body: Markdown has no viewport to collapse into, and the label
is text the reader reads (snag `markdown-details-293d48d8`, the KB usage
panel's "Claude resets: …" summary over its table). A summary holding a
heading writes it as it is. Where a blank line would break the line (a list
item, a table cell, a link) a line break sets the label off. A disclosure with
nothing to open (its body writes nothing) writes nothing, its label included.
"""
@testitem "markdown - a details' summary is its label" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :semantic] begin
    @test to_md(h.details(h.summary("S label"), h.p("B body"))) == "**S label**\n\nB body\n\n"
    resets = h.details(; class="kb-claude-resets-group")(
        h.summary("Claude resets: 1 held on 1 login"),
        h.div(class="overflow-auto")(h.table(h.thead(h.tr(h.th("Login"), h.th("Left"))),
                                             h.tbody(h.tr(h.td("b"), h.td("1 of 1"))))),
        h.small("Times are KB-host local."))
    @test to_md(resets) == "**Claude resets: 1 held on 1 login**\n\n| Login | Left |\n| --- | --- |\n" *
                           "| b | 1 of 1 |\n\nTimes are KB-host local."
    # the label keeps its inline markup, its linked id and its language
    @test to_md(h.details(h.summary("See ", h.code("x")), h.p("y"))) == "**See `x`**\n\ny\n\n"
    @test to_md(h.div(h.a("go"; href="#lbl"), h.details(h.summary("S"; id="lbl"), "B"))) ==
        "[go](#lbl)\n\n[]{#lbl}**S**\n\nB"
    @test to_md(h.div(; lang="de")(h.details(h.summary("Label"; lang="en"), "Inhalt"))) ==
        "::: {lang=\"de\"}\n\n[**Label**]{lang=\"en\"}\n\nInhalt\n\n:::\n\n"
    # nothing to open: no label (a form whose controls write nothing, a button, nothing)
    @test to_md(h.div(h.p("a"), h.details(h.summary("Edit"), h.button("Save")), h.p("b"))) == "a\n\nb\n\n"
    @test to_md(h.div(h.p("a"), h.details(h.summary("Edit"), h.form(h.button("Save"))), h.p("b"))) == "a\n\nb\n\n"
    @test to_md(h.div(h.p("a"), h.details(h.summary("Empty")), h.p("b"))) == "a\n\nb\n\n"
    # nested disclosures each write their label; an empty inner one writes none
    @test to_md(h.details(h.summary("Outer"), h.details(h.summary("Inner"), h.p("deep")))) ==
        "**Outer**\n\n**Inner**\n\ndeep\n\n"
    @test to_md(h.details(h.summary("Outer"), h.details(h.summary("Inner"), h.button("x")), h.p("after"))) ==
        "**Outer**\n\nafter\n\n"
    # a summary holding a heading writes it; an empty summary, or none, writes no label
    @test to_md(h.details(h.summary(h.h3("Title")), h.p("body"))) == "### Title\n\nbody\n\n"
    @test to_md(h.details(h.summary(), h.p("body"))) == "body\n\n"
    @test to_md(h.details(h.p("only body"))) == "only body\n\n"
    # only the first summary is the label; a later one is body content, as in HTML
    @test to_md(h.details(h.summary("First"), h.p("x"), h.summary("Second"))) == "**First**\n\nx\n\nSecond"
    # the label goes in front of the body's first content, whatever block it opens
    @test to_md(h.details(h.summary("S"), h.ul(h.li("a"), h.li("b")))) == "**S**\n\n- a\n- b\n"
    @test to_md(h.details(h.summary("S"), h.pre(h.code("code")))) == "**S**\n\n```\ncode\n```\n"
    @test to_md(h.details(h.summary("S"), h.br(), "x")) == "**S**\n\n\\\nx"
    struct OpensWithNewlines end
    Base.show(io::IO, ::MIME"text/markdown", ::OpensWithNewlines) =
        (print(io, "\n\n::: {.note}\n"); print(io, "inside\n:::\n"))
    @test to_md(h.details(h.summary("S"), OpensWithNewlines())) == "**S**\n\n::: {.note}\ninside\n:::\n"
    # where a blank line would break the line, a line break sets the label off
    @test to_md(h.ul(h.li(h.details(h.summary("S"), "B")), h.li("next"))) == "- **S**\\\n  B\n- next\n"
    @test to_md(h.table(h.tr(h.th("h")), h.tr(h.td(h.details(h.summary("S"), "B"))))) ==
        "| h |\n| --- |\n| **S**<br>B |\n\n"
    @test to_md(h.a(h.details(h.summary("S"), "B"); href="/x")) == "[**S**\\\nB](/x)"
    # a header holding a disclosure holds two paragraphs, so it is no `### ` line
    @test to_md(h.header(h.details(h.summary("S"), "B"))) == "**S**\n\nB\n"
    # in a `<pre>` body the summary is plain text in its place
    @test to_md(h.pre(h.code(h.details(h.summary("S"), "B")))) == "```\nSB\n```\n"
end

"""
The blank line after a list item or block container goes in front of the first
write that holds content, and the line endings that write opens with count
toward it. A value's `show` that opens a block with its own line endings and
prints the rest in further writes therefore gets exactly the output of one
write: nothing is written into its later writes, such as the inside of a quoted
attribute (snag `markdown-stream-ecd8c979`, reporter BayesianRegressionReports).
"""
@testitem "markdown - the boundary after a container goes before the write that holds content" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    struct Writes
        parts::Vector{String}
    end
    Base.show(io::IO, ::MIME"text/markdown", x::Writes) = foreach(p -> print(io, p), x.parts)
    note = "\n\n::: {.note data-name=\"cs-trend\"}\nbody\n:::\n\n"
    pieces = Writes(["\n\n::: {.note data-name=\"", "cs-trend", "\"}\nbody\n:::\n\n"])
    @test to_md(h.div(h.div(h.p("Prose.")), pieces)) == "Prose.\n\n" * note
    # every split into two writes gives the output of one write, after a
    # container, a list item, a paragraph and inline text
    outers = (x -> h.div(h.div(h.p("Prose.")), x), x -> h.div(h.div("one"), x),
              x -> h.div(h.ul(h.li("a")), x), x -> h.div(h.p("p"), x), x -> h.div("text", x))
    for outer in outers
        whole = to_md(outer(Writes([note])))
        @test all(i -> to_md(outer(Writes([note[1:i], note[i+1:end]]))) == whole, 1:length(note)-1)
    end
    # line endings that open a write with content count toward the blank line
    @test to_md(h.div(h.div("one"), "\ntwo")) == "one\n\ntwo"
    @test to_md(h.div(h.div("one"), "\n\ntwo")) == "one\n\ntwo"
    @test to_md(h.div(h.div("one"), "\n \ntwo")) == "one\n \ntwo"
    @test to_md(h.div(h.ul(h.li("a")), "\ntail ", h.strong("b"))) == "- a\n\ntail **b**"
    @test to_md(h.div(h.div("one"), "\ntwo ", h.em("three"))) == "one\n\ntwo *three*"
    # a write of line endings and blanks only leaves the boundary waiting
    @test to_md(h.div(h.div("one"), "\n  ", "two")) == "one\n  \n\ntwo"
    @test to_md(h.div(h.div("one"), "\n", "two")) == "one\n\ntwo"
    # the next list item still follows its item directly
    @test to_md(h.ul(h.li("a"), h.li("b"))) == "- a\n- b\n"
end

"""
Content that must stay one paragraph keeps its block containers transparent:
the text of a link or other inline element, a heading line, and a figure
caption, which Quarto reads as the figure div's last paragraph.
"""
@testitem "markdown - containers stay inline in links, headings and captions" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :semantic] begin
    @test to_md(h.div(h.a(href="/")(h.div("card"), h.div("sub")), "after")) == "[cardsub](/)after"
    @test to_md(h.strong(h.div("a"), h.div("b"))) == "**ab**"
    @test to_md(h.h2(h.div("a"), h.div("b"))) == "## ab\n"
    caption = h.figcaption(h.div(class="caption-header")(h.span(h.strong("Title"), " — short")), " — long")
    @test to_md(h.figure(id="fig-a")(h.img(src="/a.png", alt="A"), caption)) ==
        "\n\n::: {#fig-a}\n\n![](/a.png){alt=\"A\"}\n\n**Title** — short — long\n:::\n\n"
    # a caption rendered on its own (placed in a custom layout) stays one paragraph too
    @test to_md(caption) == "**Title** — short — long"
    @test to_md(h.div("before", caption, "after")) == "before\n\n**Title** — short — long\n\nafter"
end

"""
Inside content that must stay one paragraph (a link or other inline element, a
heading, a figure caption, a span), a blank line would end it, so a paragraph
there is set off by a line break, written as a `<br>` is: a hard break, a space
in a heading, `<br>` in a table cell, only between content. A paragraph in a
list item is still a paragraph; its continuation is indented under the marker.
"""
@testitem "markdown - a paragraph inside one-paragraph content is a line break" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.a(h.p("SECRET"); href="/x")) == "[SECRET](/x)"
    @test to_md(h.a(h.p("A"), h.p("B"); href="/x")) == "[A\\\nB](/x)"
    @test to_md(h.div(h.a(h.p("A"); href="/x"), "after")) == "[A](/x)\\\nafter"
    @test to_md(h.p(h.a("lead ", h.div(h.p("A")); href="/x"))) == "[lead \\\nA](/x)\n\n"
    @test to_md(h.em(h.p("A"))) == "*A*"
    @test to_md(h.strong("a", h.p("b"), "c")) == "**a\\\nb\\\nc**"
    @test to_md(h.h2("T ", h.p("A"))) == "## T  A\n"
    @test to_md(h.figure(h.img(src="/a.png", alt="A"), h.figcaption("cap ", h.p("long")))) ==
        "\n\n::: {}\n\n![](/a.png){alt=\"A\"}\n\ncap \\\nlong\n:::\n\n"
    @test to_md(h.figcaption(h.p("a"), h.p("b"))) == "a\\\nb"
    @test to_md(h.ul(h.li(h.span(h.p("A"), h.p("B"); lang="de")))) == "- [A\\\n  B]{lang=\"de\"}\n"
    @test to_md(h.table(h.tr(h.th("A")), h.tr(h.td(h.a(h.p("A"), h.p("B"); href="/x"))))) ==
        "| A |\n| --- |\n| [A<br>B](/x) |\n\n"
    # a `<br>` before the paragraph is the same line break, not a second one
    @test to_md(h.a("a", h.br(), h.p("b"); href="/x")) == "[a\\\nb](/x)"
    # a paragraph directly in a list item keeps its indented continuation
    @test to_md(h.ul(h.li("lead ", h.p("SECRET")))) == "- lead \n\n  SECRET\n\n"
    @test to_md(h.div("t", h.p("x"), "u")) == "t\n\nx\n\nu"

    # a `markdown_div` span holds its content in one paragraph (snag `markdown-div-spa-e5788bf2`)
    struct Labelled
        content
    end
    Base.show(io::IO, m::MIME"text/markdown", x::Labelled) =
        HTMX.markdown_div(io; class="x") do io
            print(io, "*lbl*")
            show(io, m, h.div(x.content))
        end
    secret = Labelled(h.p("SECRET"))
    @test to_md(h.ul(h.li(secret))) == "- [*lbl*\\\n  SECRET]{.x}\n"
    @test to_md(h.a(secret; href="/x")) == "[[*lbl*\\\nSECRET]{.x}](/x)"
    @test to_md(h.h2(secret)) == "## [*lbl* SECRET]{.x}\n"
    @test to_md(h.table(h.thead(h.tr(h.th("A"))), h.tbody(h.tr(h.td(secret))))) ==
        "| A |\n| --- |\n| [*lbl*<br>SECRET]{.x} |\n\n"
    @test to_md(h.ul(h.li(Labelled([h.p("A"), h.p("B")])))) == "- [*lbl*\\\n  A\\\n  B]{.x}\n"
    @test to_md(h.div("t", secret)) == "t\n\n::: {.x}\n\n*lbl*\n\nSECRET\n\n:::\n\n"
end

"""
An `<a>` that names no target is no link in Markdown: one without `href`,
such as an htmx-only `h.a("x"; hx_get=…)`, which HTML has represent its
contents, and one whose `href` is empty or a bare `#`, the usual placeholder
on a script-driven link. Its Markdown is that content, written like a `span`
(block children stay blocks, a linked id is still anchored), never `[x]()` or
`[x](#)`, which Pandoc's Typst writer turns into `#link("")` and `#link()`,
both refused by Typst. A real fragment such as `#t` stays a link.
"""
@testitem "markdown - an a without a target renders its content" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.p("Länder: ", h.a("Bayern"; hx_get="/region/09", hx_target="#x"), " · ",
                    h.a("Berlin"; href="/region/11"))) == "Länder: Bayern · [Berlin](/region/11)\n\n"
    @test to_md(h.a("x"; href=nothing)) == "x"
    @test to_md(h.a("x"; href=false)) == "x"
    @test to_md(h.a(hx_get="/")) == ""
    @test to_md(h.a("z"; href="")) == "z"
    @test to_md(h.p("Länder: ", h.a("Hessen"; href="#", hx_get="/region/06", onclick="event.preventDefault()"),
                    " · ", h.a("Nach oben"; href="#"))) == "Länder: Hessen · Nach oben\n\n"
    @test to_md(h.a(h.div("card"); href="#")) == "card"
    @test to_md(h.a("x"; href="#t")) == "[x](#t)"
    @test to_md(h.a("x"; href="/")) == "[x](/)"
    @test to_md(h.a(h.strong("b"); hx_get="/")) == "**b**"
    @test to_md(h.div(h.a(h.div("card"), h.div("sub"); hx_get="/c"), "after")) == "card\n\nsub\n\nafter"
    @test to_md(h.h2(h.a("T"; hx_get="/"))) == "## T\n"
    @test to_md(h.header(h.a("Home"; hx_get="/"))) == "### Home\n"
    @test to_md(h.ul(h.li(h.a("one"; hx_get="/1")), h.li(h.a("two"; hx_get="/2")))) == "- one\n- two\n"
    @test to_md(h.table(h.tr(h.th("a")), h.tr(h.td(h.a("x"; hx_get="/"))))) == "| a |\n| --- |\n| x |\n\n"
    @test to_md(h.p(h.a(lang="en")("word"))) == "[word]{lang=\"en\"}\n\n"
    @test to_md(h.div(h.a("go"; href="#t"), h.p(h.a(id="t")("target")))) == "[go](#t)\n\n[]{#t}target\n\n"
end

"""
A non-`Node` child is spliced into the running line unless its type declares
`HTMX.markdown_block`, which delimits it like a `div` among a node's children.
Inside a link it stays inline.
"""
@testitem "markdown - markdown_block delimits non-Node children" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    struct InlineThing end
    struct BlockThing end
    Base.show(io::IO, ::MIME"text/markdown", ::InlineThing) = print(io, "[i]")
    Base.show(io::IO, ::MIME"text/markdown", ::BlockThing) = print(io, "**A:** 1")
    HTMX.markdown_block(::BlockThing) = true

    @test !HTMX.markdown_block(InlineThing())
    @test to_md(h.div(InlineThing(), InlineThing())) == "[i][i]"
    @test to_md(h.div(BlockThing(), BlockThing())) == "**A:** 1\n\n**A:** 1"
    @test to_md(h.div("lead", BlockThing(), "tail")) == "lead\n\n**A:** 1\n\ntail"
    @test to_md(h.div([BlockThing(), BlockThing()])) == "**A:** 1\n\n**A:** 1"
    @test to_md(h.a(href="/")(BlockThing(), "x")) == "[**A:** 1x](/)"
end

"""
A non-Node value's Markdown `show` runs while the document is written, once per
occurrence. It runs twice when its output holds the only link to an element id
(the document then renders again with that link), and once more under a
`<header>` or in a `<details>`' label `<summary>`, whose layout is probed;
nested headers are probed once each. Nodes
it prints render in their final Markdown context, and IO properties are read
where it is written.
"""
@testitem "markdown - foreign rendering runs once per occurrence" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    struct Counted
        calls::Base.RefValue{Int}
        content
    end
    function Base.show(io::IO, m::MIME"text/markdown", x::Counted)
        x.calls[] += 1
        write_md(io, m, x.content)
    end
    calls = Ref(0)
    wrapped = Counted(calls, h.a("go"; href="#t"))
    node = h.div(h.p(id="t")("target"), wrapped)
    @test to_md(node) == "::: {#t}\n\ntarget\n\n:::\n\n[go](#t)"
    @test calls[] == 2  # the only link to `t` is its own: a second render writes the id
    @test node.children[2] === wrapped
    calls[] = 0
    @test to_md(h.div(h.p(id="t")("target"), h.a("back"; href="#t"), wrapped)) ==
        "::: {#t}\n\ntarget\n\n:::\n\n[back](#t)[go](#t)"
    @test calls[] == 1  # the tree names `t` itself
    calls[] = 0
    @test to_md(h.span(wrapped, wrapped)) == "[go](#t)[go](#t)"
    @test calls[] == 2  # occurrences are independent; no element `t`, no second render

    calls[] = 0
    deep = foldl((node, _) -> h.header(node), 1:32; init=Counted(calls, h.span("title")))
    @test to_md(deep) == "### title\n"
    @test calls[] == 2  # the innermost header's probe and its render
    calls[] = 0
    @test to_md(h.header(h.header(h.p("x"), Counted(calls, "c")))) == "x\n\nc\n"
    @test calls[] == 1  # the probe stops at the paragraph
    calls[] = 0
    @test to_md(h.h2(Counted(calls, h.span("a", h.br(), "b")))) == "## a b\n"
    @test calls[] == 1
    @test to_md(h.ul(h.li(Counted(Ref(0), h.div(lang="en")("word"))))) ==
        "- [word]{lang=\"en\"}\n"
    # A disclosure's body renders once; its label's summary is probed, then
    # written, and neither runs when the body writes nothing.
    calls[] = 0
    @test to_md(h.details(h.summary("S"), Counted(calls, h.p("b")))) == "**S**\n\nb\n\n"
    @test calls[] == 1
    calls[] = 0
    @test to_md(h.details(h.summary(Counted(calls, "S")), h.p("b"))) == "**S**\n\nb\n\n"
    @test calls[] == 2
    calls[] = 0
    @test to_md(h.details(h.summary(Counted(calls, "S")), h.button("x"))) == ""
    @test calls[] == 0

    struct Contextual end
    Base.show(io::IO, ::MIME"text/markdown", ::Contextual) =
        print(io, get(io, :md_table_cell, false) ? "cell" : "body")
    @test to_md(h.p(Contextual())) == "body\n\n"
    @test to_md(h.table(h.tr(h.th("x")), h.tr(h.td(Contextual())))) ==
        "| x |\n| --- |\n| cell |\n\n"

    struct WithContext end
    Base.show(io::IO, m::MIME"text/markdown", ::WithContext) =
        show(IOContext(io, :md_table_cell => true), m, h.span(Contextual()))
    @test to_md(h.div(WithContext())) == "cell"

    struct SplitLink end
    function Base.show(io::IO, m::MIME"text/markdown", ::SplitLink)
        print(io, "[go](#")
        show(io, m, h.span("t"))
        print(io, ')')
    end
    @test to_md(h.div(h.p(id="t")("target"), SplitLink())) ==
        "::: {#t}\n\ntarget\n\n:::\n\n[go](#t)"

    struct Broken end
    Base.show(io::IO, ::MIME"text/markdown", ::Broken) = error("broken renderer")
    @test_throws ErrorException to_md(h.header(Broken()))

    # A `show` that catches exceptions cannot hide a block from the header probe
    struct Catching
        content
    end
    Base.show(io::IO, m::MIME"text/markdown", x::Catching) =
        try show(io, m, x.content) catch; print(io, "error") end
    @test to_md(h.header(Catching(h.p("block")))) == "block\n\n"
end

"""
A non-Node value's Markdown `show` renders the nodes it prints inside its own
call, wherever the value sits, so state it holds while printing applies to
them: here a depth counter, in HTMXObjects scoped values such as a heading
level, an audience or a private mark. A `show` that wraps itself in a node when
it is not handed HTMX's stream, or that writes block boundaries itself,
renders once and does not recurse (snag `markdown-deferre-172dda7c`).
"""
@testitem "markdown - foreign show renders its nodes inside its own call" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    struct Level
        depth::Base.RefValue{Int}
        child
    end
    function Base.show(io::IO, m::MIME"text/markdown", x::Level)
        x.depth[] += 1
        try
            show(io, m, h.div(x.child))
        finally
            x.depth[] -= 1
        end
    end
    struct Depth
        depth::Base.RefValue{Int}
    end
    Base.show(io::IO, ::MIME"text/markdown", x::Depth) = print(io, "depth=", x.depth[])
    d = Ref(0)
    level = Level(d, Depth(d))
    @test to_md(level) == "depth=1"
    @test to_md(h.div(level)) == "depth=1"
    @test to_md(h.header(level)) == "### depth=1\n"
    @test to_md(h.ul(h.li(level))) == "- depth=1\n"
    @test to_md(h.table(h.tr(h.th("x")), h.tr(h.td(level)))) == "| x |\n| --- |\n| depth=1 |\n\n"
    @test to_md(h.div(Level(d, Level(d, Depth(d))))) == "depth=2"
    @test d[] == 0

    struct SelfWrap
        content
    end
    Base.show(io::IO, m::MIME"text/markdown", x::SelfWrap) = io isa HTMX._MDStream ?
        (print(io, "["); write_md(io, m, x.content); print(io, "]")) : show(io, m, h.div(x))
    @test to_md(SelfWrap("a")) == "[a]"
    @test to_md(h.div(SelfWrap("a"))) == "[a]"
    @test to_md(h.p("x ", SelfWrap(h.em("a")))) == "x [*a*]\n\n"

    struct Fenced
        content
    end
    function Base.show(io::IO, m::MIME"text/markdown", x::Fenced)
        io isa HTMX._MDStream || return show(io, m, h.div(x))
        HTMX._md_block_start(io)
        HTMX._md_blank_line(io)
        print(io, "::: {.mark}\n\n")
        show(io, m, h.div(x.content))
        HTMX._md_end_line(io)
        print(io, ":::\n\n")
    end
    @test to_md(Fenced(h.p("inside"))) == "::: {.mark}\n\ninside\n\n:::\n\n"
    @test to_md(h.div("text", Fenced("inside"), "after")) ==
        "text\n\n::: {.mark}\n\ninside\n\n:::\n\nafter"
end

"""
A non-Node value's Markdown `show` writes a Pandoc div through the public
`HTMX.markdown_div`, without HTMX's internal stream type: a fenced div of its
own paragraph at top level and among a node's children, a span where a fence
would break the line, verbatim in a `<pre>` body. `HTMX.markdown_block_context`
tells which applies.
"""
@testitem "markdown - a foreign show writes a Pandoc div through markdown_div" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    struct Note
        content
        kw
    end
    Note(content; kw...) = Note(content, kw)
    const CALLS = Ref(0)
    Base.show(io::IO, m::MIME"text/markdown", x::Note) =
        HTMX.markdown_div(io; x.kw...) do io
            CALLS[] += 1
            write_md(io, m, x.content)
        end
    calls(x) = (CALLS[] = 0; out = to_md(x); (out, CALLS[]))

    # A fenced div that starts a paragraph of its own, at top level and among
    # a node's children
    @test to_md(Note(h.p("inside"); class="mark")) == "::: {.mark}\n\ninside\n\n:::\n\n"
    @test to_md(Note("inside"; class="mark")) == "::: {.mark}\n\ninside\n:::\n\n"
    @test to_md(h.div("before", Note("text"; class="note"), "after")) ==
        "before\n\n::: {.note}\n\ntext\n:::\n\nafter"
    @test to_md(h.article(h.h2("T"), Note(h.p("x"); class="note"), h.p("after"))) ==
        "\n---\n\n## T\n\n::: {.note}\n\nx\n\n:::\n\nafter\n\n\n"
    @test to_md(h.div(h.ul(h.li("a")), Note("x"; class="n"))) == "- a\n\n::: {.n}\n\nx\n:::\n\n"
    @test calls(Note(Note(h.p("x"); class="inner"); class="outer")) ==
        ("::: {.outer}\n\n::: {.inner}\n\nx\n\n:::\n\n:::\n\n", 2)
    # A header holding one has blocks, and the probe does not call `f`
    @test calls(h.header(Note("x"; class="n"))) == ("::: {.n}\n\nx\n:::\n\n", 1)

    # The attribute block: id, classes, then the other keywords in order
    @test to_md(Note("x"; id="n1", class="a b-c", custom_style="Note", data_x=nothing,
                     hidden=false, open=true)) ==
        "::: {#n1 .a .b-c custom-style=\"Note\" open=\"true\"}\n\nx\n:::\n\n"
    @test to_md(Note("x"; id="1 x", class="a 1b")) == "::: {id=\"1 x\" class=\"a 1b\"}\n\nx\n:::\n\n"
    @test to_md(Note("x")) == "::: {}\n\nx\n:::\n\n"
    # `lang` is the language of the content
    @test to_md(h.div(Note([h.p(h.span("w"; lang="en")), h.p(h.span("v"; lang="de"))]; lang="en"))) ==
        "::: {lang=\"en\"}\n\nw\n\n[v]{lang=\"de\"}\n\n:::\n\n"

    # Where a fence would break the line, a span on that line
    @test to_md(h.table(h.tr(h.th("h")), h.tr(h.td(Note(h.p("x"); class="note"))))) ==
        "| h |\n| --- |\n| [x]{.note} |\n\n"
    @test to_md(h.ul(h.li(Note(h.div("x"); class="note")), h.li("y"))) == "- [x]{.note}\n- y\n"
    @test to_md(h.p(h.a(Note("x"; class="n"); href="/x"))) == "[[x]{.n}](/x)\n\n"
    @test to_md(h.h2("T ", Note("x"; class="n"))) == "## T [x]{.n}\n"
    # A `<pre>` body is verbatim
    @test to_md(h.pre(h.code(Note("x = 1"; class="n")))) == "```\nx = 1\n```\n"

    # In-page links: an id inside the div that a link outside points at, and
    # a link inside it, the only one to its id, which renders the tree again
    @test calls(h.div(h.a("go"; href="#t"), Note(h.p("t"; id="t"); class="n"))) ==
        ("[go](#t)\n\n::: {.n}\n\n::: {#t}\n\nt\n\n:::\n\n:::\n\n", 1)
    @test calls(h.div(Note(h.a("go"; href="#t"); class="n"), h.p("t"; id="t"))) ==
        ("::: {.n}\n\n[go](#t)\n:::\n\n::: {#t}\n\nt\n\n:::\n\n", 2)
    @test calls(Note([h.a("go"; href="#t"), h.p("t"; id="t")]; class="n")) ==
        ("::: {.n}\n\n[go](#t)\n\n::: {#t}\n\nt\n\n:::\n\n:::\n\n", 2)

    # Through an `IOContext` around HTMX's stream: the fence is placed in the
    # stream, and `f` keeps the wrapper's properties
    struct Wrap
        x
    end
    Base.show(io::IO, m::MIME"text/markdown", w::Wrap) = show(IOContext(io, :k => 1), m, w.x)
    struct Prop end
    Base.show(io::IO, ::MIME"text/markdown", ::Prop) = print(io, "k=", get(io, :k, 0))
    @test to_md(h.div("text", Wrap(Note("in"; class="n")), "after")) ==
        "text\n\n::: {.n}\n\nin\n:::\n\nafter"
    @test to_md(Wrap(Note(Prop(); class="n"))) == "::: {.n}\n\nk=1\n:::\n\n"
    @test to_md(h.ul(h.li(Wrap(Note(Prop(); class="n"))))) == "- [k=1]{.n}\n"

    # Where a block can start
    struct Where end
    Base.show(io::IO, ::MIME"text/markdown", ::Where) =
        print(io, HTMX.markdown_block_context(io) ? "block" : "line")
    @test to_md(Where()) == "block"
    @test to_md(h.div(Where())) == "block"
    @test to_md(h.figure(Where())) == "\n\n::: {}\n\nblock\n:::\n\n"
    @test to_md(h.blockquote(Where())) == "> block\n\n"
    @test to_md(h.ul(h.li(Where()))) == "- line\n"
    @test to_md(h.table(h.tr(h.td(Where())))) == "| line |\n| --- |\n\n"
    @test to_md(h.h2(Where())) == "## line\n"
    @test to_md(h.p(h.a(Where(); href="/"))) == "[line](/)\n\n"
    @test to_md(h.pre(Where())) == "```\nline\n```\n"
    @test to_md(Wrap(h.ul(h.li(Wrap(Where()))))) == "- line\n"

    # Public names, not exported
    @static if VERSION >= v"1.11.0-DEV.469"
        @test all(n -> Base.ispublic(HTMX, n), (:markdown_block, :markdown_div, :markdown_block_context))
    end
    @test !any(n -> Base.isexported(HTMX, n), (:markdown_block, :markdown_div, :markdown_block_context))
end

"""
A non-Node value that prints a node into an `IOContext` around HTMX's stream
renders in that stream's current context. Its output and boundaries match a
direct render, including when the nested tree holds other values. Whitespace
text nodes still drop indentation; whitespace a foreign show writes is literal.
"""
@testitem "markdown - nested render in an IOContext writes as it streams" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    struct InContext
        content
    end
    Base.show(io::IO, m::MIME"text/markdown", x::InContext) = show(IOContext(io, :k => 1), m, x.content)
    struct Text
        s::String
    end
    Base.show(io::IO, ::MIME"text/markdown", x::Text) = print(io, x.s)
    outers = (c -> h.div(h.div("a"), c, "b"), c -> h.div(h.ul(h.li("i")), c, "b"),
              c -> h.p("x", h.br(), c, "y"), c -> h.ul(h.li("a"), c, h.li("b")))
    inners = ((h.section(h.p("s"), h.span(" t")), h.section(h.p("s"), Text(" t"))),
              (h.div(" ", h.p("s")), h.div(Text(" "), h.p("s"))),
              (h.span("\n", "z"), h.span(Text("\n"), "z")))
    for outer in outers, (plain, other) in inners
        @test to_md(outer(InContext(plain))) == to_md(outer(plain))
        @test to_md(outer(InContext(other))) == to_md(outer(other))
    end
    @test to_md(h.div(h.div("a"), InContext(h.section(h.p("s"), Text(" t"))), "b")) ==
        "a\n\n---\n\ns\n\n t\nb"
end

"""
An image is inline, as in HTML, and its alt text is a Pandoc attribute rather
than the image description: a described image alone in its paragraph is a
Pandoc implicit figure, whose caption Quarto takes from the description while
the image loses its alt text (a PDF/UA-1 build then fails). A figure still
gives its image its own paragraph, ahead of the caption.
"""
@testitem "markdown - img keeps its alt text as an attribute" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    img = h.img(src="/a.png", alt="A")
    @test to_md(h.div(img)) == "![](/a.png){alt=\"A\"}"
    @test to_md(h.p("See ", img, " here.")) == "See ![](/a.png){alt=\"A\"} here.\n\n"
    @test to_md(h.h2(h.img(src="/i.png", alt="Icon"), " Title")) == "## ![](/i.png){alt=\"Icon\"} Title\n"
    @test to_md(h.a(href="/")(img)) == "[![](/a.png){alt=\"A\"}](/)"
    @test to_md(h.table(h.tr(h.th("x")), h.tr(h.td(img)))) ==
        "| x |\n| --- |\n| ![](/a.png){alt=\"A\"} |\n\n"
    # no alt attribute, an empty (decorative) alt, and a value needing escapes
    @test to_md(h.img(src="/a.png")) == "![](/a.png)"
    @test to_md(h.img(src="/a.png", alt="")) == "![](/a.png){alt=\"\"}"
    @test to_md(h.img(src="/a.png", alt="say \"hi\" \\ ok\nnext")) ==
        "![](/a.png){alt=\"say \\\"hi\\\" \\\\ ok next\"}"
    @test to_md(h.img(alt="no source")) == ""
    # in a figure every child is its own paragraph and the caption comes last
    @test to_md(h.figure(id="fig-r")(h.figcaption("Radon"), img)) ==
        "\n\n::: {#fig-r}\n\n![](/a.png){alt=\"A\"}\n\nRadon\n:::\n\n"
    @test to_md(h.figure(img, h.img(src="/b.png", alt="B"))) ==
        "\n\n::: {}\n\n![](/a.png){alt=\"A\"}\n\n![](/b.png){alt=\"B\"}\n:::\n\n"
    @test to_md(h.figure("text", h.figcaption("Cap"))) == "\n\n::: {}\n\ntext\n\nCap\n:::\n\n"
    @test to_md(h.figure("text")) == "\n\n::: {}\n\ntext\n:::\n\n"
end

"""
An `<ol>` numbers its items from its `start`, as the HTML shows them. A list
directly after another list starts after a blank line, and one of the same kind
also after a `<!-- -->` line, so adjacent lists stay apart in CommonMark and
Pandoc readers (a change of bullet character does not split a Pandoc list).
"""
@testitem "markdown - ordered lists are numbered and adjacent lists stay apart" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    import Markdown
    @test to_md(h.ol(h.li("one"), h.li("two"))) == "1. one\n2. two\n"
    @test to_md(h.ol(start=3)(h.li("c"), h.li("d"))) == "3. c\n4. d\n"
    @test to_md(h.ol(start="7")(h.li("g"))) == "7. g\n"
    @test to_md(h.ol(h.li(h.p("a")), h.li(h.p("b")))) == "1. a\n\n2. b\n\n"
    # refused: CommonMark list numbers are 0-999999999, so these starts have no Markdown form
    @test_throws ArgumentError to_md(h.ol(start="x")(h.li("a")))
    @test_throws ArgumentError to_md(h.ol(start=-1)(h.li("a")))

    @test to_md(h.div(h.ul(h.li("a")), h.ol(h.li("b")))) == "- a\n\n1. b\n"
    @test to_md(h.div(h.ol(h.li("a")), h.ul(h.li("b")))) == "1. a\n\n- b\n"
    @test to_md(h.div(h.ul(h.li("a")), h.ul(h.li("b")))) == "- a\n\n<!-- -->\n\n- b\n"
    @test to_md(h.div(h.ol(h.li("a")), h.ol(h.li("b")))) == "1. a\n\n<!-- -->\n\n1. b\n"
    @test to_md(h.div(h.div(h.ul(h.li("a"))), h.div(h.ul(h.li("b"))))) == "- a\n\n<!-- -->\n\n- b\n"
    # lists separated by content, or by an empty list, need no separator
    @test to_md(h.div(h.ul(h.li("a")), h.p("x"), h.ul(h.li("b")))) == "- a\n\nx\n\n- b\n"
    @test to_md(h.div(h.p("x"), h.ul(), h.ul(h.li("b")))) == "x\n\n- b\n"
    # a nested list keeps the outer numbering going
    @test to_md(h.ol(h.li("a", h.ul(h.li("x"))), h.li("b"))) == "1. a\n\n   - x\n2. b\n"
    @test to_md(h.table(h.tr(h.th("x")), h.tr(h.td(h.ol(h.li("a"), h.li("b")))))) ==
        "| x |\n| --- |\n| 1. a<br>2. b |\n\n"

    lists(s) = [(x.ordered, length(x.items)) for x in Markdown.parse(s).content if x isa Markdown.List]
    @test lists(to_md(h.ol(start=3)(h.li("c"), h.li("d")))) == [(3, 2)]
    @test lists(to_md(h.div(h.ul(h.li("a")), h.ol(h.li("b"))))) == [(-1, 1), (1, 1)]
    @test lists(to_md(h.div(h.ul(h.li("a")), h.ul(h.li("b"))))) == [(-1, 1), (-1, 1)]
end

"""
An element whose `lang` differs from the enclosing language is written in a
Pandoc language scope, which Quarto carries into its output: a block as a
`::: {lang="…"}` fenced div, inline content (and a block inside a list item,
table cell, heading or caption, where a fence would break the line) as a
`[…]{lang="…"}` span. `<html lang>` is the document language and writes
nothing; a `<pre>` body stays verbatim.
"""
@testitem "markdown - lang becomes a Pandoc language scope" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    @test to_md(h.div(h.p("Deutsch."), h.div(lang="en")(h.p("English.")))) ==
        "Deutsch.\n\n::: {lang=\"en\"}\n\nEnglish.\n\n:::\n\n"
    @test to_md(h.div(lang="en")("plain")) == "::: {lang=\"en\"}\n\nplain\n\n:::\n\n"
    @test to_md(h.p("Das ", h.span(lang="en")("word"), " hier.")) == "Das [word]{lang=\"en\"} hier.\n\n"
    @test to_md(h.h2(lang="en")("Title")) == "::: {lang=\"en\"}\n\n## Title\n:::\n\n"
    @test to_md(h.h2("Titel ", h.span(lang="en")("word"))) == "## Titel [word]{lang=\"en\"}\n"
    @test to_md(h.p(h.a(href="/x", lang="en")("link"))) == "[[link](/x)]{lang=\"en\"}\n\n"
    # only a change of language is written; html's lang is the document's
    @test to_md(h.html(lang="de")(h.body(h.p("Hallo"), h.div(lang="en")(h.p("Hi")), h.div(lang="DE")(h.p("Wieder"))))) ==
        "Hallo\n\n::: {lang=\"en\"}\n\nHi\n\n:::\n\nWieder\n\n"
    @test to_md(h.div(lang="en")(h.p("a"), h.p(lang="en")("b"))) == "::: {lang=\"en\"}\n\na\n\nb\n\n:::\n\n"
    # a list item, a cell, a row and a caption stay on their line
    @test to_md(h.ul(h.li("a"), h.li(lang="en")("b"), h.li(h.div(lang="en")("c")))) ==
        "- a\n- [b]{lang=\"en\"}\n- [c]{lang=\"en\"}\n"
    table = h.table(h.tr(h.th("Begriff"), h.th(lang="en")("Term")), h.tr(lang="en")(h.td("dog"), h.td(lang="de")("Hund")))
    @test to_md(h.html(lang="de")(table)) ==
        "| Begriff | [Term]{lang=\"en\"} |\n| --- | --- |\n| [dog]{lang=\"en\"} | Hund |\n\n"
    @test to_md(h.figure(id="fig-e")(h.img(src="/a.png", alt="A"), h.figcaption(lang="en")("Cap"))) ==
        "\n\n::: {#fig-e}\n\n![](/a.png){alt=\"A\"}\n\n[Cap]{lang=\"en\"}\n:::\n\n"
    # nothing to tag: an empty lang, an empty span, a <pre> body
    @test to_md(h.p(lang="")("x")) == "x\n\n"
    @test to_md(h.p("a", h.span(lang="en"), "b")) == "ab\n\n"
    @test to_md(h.pre(h.code(h.span(lang="en")("x = 1")))) == "```\nx = 1\n```\n"
end

"""
An element's `id` is written only when an in-page link of the same document
points at it, so Markdown without in-page links, and every id that only names
an hx-swap target, stays as it was. The link can come before or after its
target, from an `<a href>` anywhere in the rendered value, from a string, or
from the Markdown of a non-`Node` child. A `<pre>` body writes no ids.
"""
@testitem "markdown - only ids that in-page links point at are written" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    struct LinkThing end
    Base.show(io::IO, ::MIME"text/markdown", ::LinkThing) = print(io, "[go](#t)")
    target = h.div(id="t")(h.p("x"))
    written = "::: {#t}\n\nx\n\n:::\n\n"
    go = h.a("go"; href="#t")

    @test to_md(target) == "x\n\n"
    @test to_md(h.div(h.table(h.tr(h.th("k")), h.tr(id="row-1")(h.td("a"))), h.div(id="detail-slot-1")("b"))) ==
        "| k |\n| --- |\n| a |\n\nb"
    @test to_md(h.div(h.p(go), target)) == "[go](#t)\n\n" * written
    @test to_md(h.div(target, h.p(go))) == written * "[go](#t)\n\n"
    @test to_md([h.p(go), target]) == "[go](#t)\n\n" * written
    @test to_md(h.div("see [go](#t)", target)) == "see [go](#t)\n\n" * written
    @test to_md(h.div(LinkThing(), target)) == "[go](#t)\n\n" * written
    # Attribute dictionaries can hold values whose string representation is a view.
    struct ViewID end
    Base.string(::ViewID) = SubString("xt", 2)
    view_target = Node(:div, Dict(:id => ViewID()), [h.p("x")])
    @test to_md(h.div(LinkThing(), view_target)) == "[go](#t)\n\n" * written
    stream = HTMX._MDStream(IOContext(IOBuffer()))
    @test only(Base.return_types(HTMX._md_link_id, (typeof(stream), Node))) <: Union{Nothing,AbstractString}
    # only the ids that are linked; other pages' fragments and `#` are not in-page links
    @test to_md(h.div(go, h.p(id="u")("y"))) == "[go](#t)\n\ny\n\n"
    @test to_md(h.div(h.a("x"; href="/p#t"), h.a("y"; href="#"), target)) == "[x](/p#t)y\n\nx\n\n"
    @test to_md(h.div(go, h.pre(h.code(h.span(id="t")("x = 1"))))) == "[go](#t)\n\n```\nx = 1\n```\n"
end

"""
A linked id is written where Pandoc keeps it as a label for Quarto's Typst
output, which stops on a link to a missing label. A block element is a fenced
div `::: {#id}`, carrying its language in the same attribute block. A heading
writes `{#id}` on its line. Anything else (inline content, an image, a list
item, a caption, an element with no Markdown of its own, and a block where a
fence would break the line) gets an empty anchor span `[]{#id}` in front of it:
Pandoc's Typst writer drops an image's own id, and Typst keeps one label per
position, so two anchors in a row are kept apart by a zero-width space. An id
the `#` shorthand cannot spell is written `id="…"`.
"""
@testitem "markdown - a linked id is written as a Pandoc identifier" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    go = h.a("go"; href="#t")
    linked(x) = to_md(h.div(go, x))

    @test linked(h.p(id="t")("x")) == "[go](#t)\n\n::: {#t}\n\nx\n\n:::\n\n"
    @test linked(h.div(id="t", lang="en")(h.p("x"))) == "[go](#t)\n\n::: {#t lang=\"en\"}\n\nx\n\n:::\n\n"
    @test linked(h.pre(id="t")(h.code("x = 1"))) == "[go](#t)\n\n::: {#t}\n\n```\nx = 1\n```\n:::\n\n"
    @test linked(h.blockquote(h.p(id="t")("x"))) == "[go](#t)\n\n> ::: {#t}\n> \n> x\n> \n> :::\n\n"
    # a header holding a linked block still renders its blocks unprefixed
    @test linked(h.header(h.span("Label"), h.div(id="t")("x"))) == "[go](#t)\n\nLabel\n\n::: {#t}\n\nx\n\n:::\n\n"

    @test linked(h.h2(id="t")("Title")) == "[go](#t)\n\n## Title {#t}\n"
    @test linked(h.h2(id="t", lang="en")("Title")) == "[go](#t)\n\n::: {lang=\"en\"}\n\n## Title {#t}\n:::\n\n"
    @test linked(h.ul(h.li(h.h2(id="t")("Title")))) == "[go](#t)\n\n- ## Title {#t}\n"
    @test linked(h.ul(h.li(h.h2(id="t", lang="en")("Title")))) == "[go](#t)\n\n- []{#t}[## Title]{lang=\"en\"}\n"
    @test to_md(h.div(h.a("a"; href="#a/b"), h.h2(id="a/b")("Drei"))) == "[a](#a/b)\n\n## Drei {id=\"a/b\"}\n"
    @test to_md(h.div(h.a("a"; href="#ü-1.x:y"), h.h2(id="ü-1.x:y")("Ü"))) == "[a](#ü-1.x:y)\n\n## Ü {#ü-1.x:y}\n"

    @test to_md(h.p(go, " Text ", h.span(id="t")("Wort"), " mehr")) == "[go](#t) Text []{#t}Wort mehr\n\n"
    @test to_md(h.p(go, " ", h.span(id="t", lang="en")("word"))) == "[go](#t) []{#t}[word]{lang=\"en\"}\n\n"
    @test to_md(h.p(go, " ", h.img(id="t", src="/a.png", alt="A"))) == "[go](#t) []{#t}![](/a.png){alt=\"A\"}\n\n"
    @test to_md(h.p(go, h.span(id="t")())) == "[go](#t)[]{#t}\n\n"
    @test to_md(h.p(go, h.a("u"; href="#u"), h.span(id="t")(h.span(id="u")("x")))) ==
        "[go](#t)[u](#u)[]{#t}\u200b[]{#u}x\n\n"
    @test linked(h.hr(id="t")) == "[go](#t)[]{#t}\n\n---\n"
    @test linked(h.ul(h.li(id="t")("item"))) == "[go](#t)\n\n- []{#t}item\n"
    @test linked(h.ul(h.li(id="t", lang="en")("item"))) == "[go](#t)\n\n- []{#t}[item]{lang=\"en\"}\n"
    @test linked(h.ul(h.li(h.div(id="t")(h.p("a"))))) == "[go](#t)\n\n- []{#t}a\n\n"
    @test linked(h.figure(id="fig-r")(h.img(src="/a.png", alt="A"), h.figcaption(id="t")("Radon"))) ==
        "[go](#t)\n\n::: {#fig-r}\n\n![](/a.png){alt=\"A\"}\n\n[]{#t}Radon\n:::\n\n"
end

"""
A section's (or article's) id goes on the heading that opens it,
`## Eins {#id}`, which is Pandoc's own model of a section; Pandoc writes it back
as `<section id>`. A section that does not open with a heading, or whose heading
writes a linked id of its own, is a fenced div instead.
"""
@testitem "markdown - a linked section id goes on its opening heading" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    go = h.a("go"; href="#t")
    linked(x) = to_md(h.div(go, x))
    @test to_md(h.article(h.section(id="t")(h.h2("Eins"), h.p("Text")), h.p(h.a("zu Eins"; href="#t")))) ==
        "\n---\n\n\n---\n\n## Eins {#t}\nText\n\n\n[zu Eins](#t)\n\n\n"
    @test linked(h.article(id="t")(h.h1("Eins"))) == "[go](#t)\n\n---\n\n# Eins {#t}\n\n"
    # the heading's own id, when nothing links to it, gives way
    @test linked(h.section(id="t")(h.h2(id="h")("Eins"))) == "[go](#t)\n\n---\n\n## Eins {#t}\n\n"
    @test linked(h.section(id="t", lang="en")(h.h2("One"))) ==
        "[go](#t)\n\n::: {lang=\"en\"}\n\n\n---\n\n## One {#t}\n\n:::\n\n"
    @test linked(h.section(id="t")(h.p("Text"), h.h2("Später"))) ==
        "[go](#t)\n\n::: {#t}\n\n\n---\n\nText\n\n## Später\n\n:::\n\n"
    @test to_md(h.div(go, h.a("h"; href="#h"), h.section(id="t")(h.h2(id="h")("Eins")))) ==
        "[go](#t)[h](#h)\n\n::: {#t}\n\n\n---\n\n## Eins {#h}\n\n:::\n\n"
end

"""
`HTMX.with_markdown_seams(f, false)` writes every `<article>` and `<section>`
inside `f` as a `<div>` is, without the leading `---` seam (which Pandoc turns
into a horizontal rule in a PDF). Its linked id still goes on the opening
heading, else a fenced div, and its own `lang` is still a fenced div; an `<hr>`
still writes `---`. The setting is a scoped value, so a fresh render inside a
value's own `show` and a spawned task see it, and a nested
`with_markdown_seams(g, true)` writes the seam again. Requested by HTMXObjects
for report/PDF Markdown (todo `00xgjdx`, user decision `1o8j77d`).
"""
@testitem "markdown - with_markdown_seams switches the section and article seam" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    # a value whose show renders its node in a fresh stream, and one that switches the seam on
    struct Fresh; n::HTMX.Node; end
    Base.show(io::IO, m::MIME"text/markdown", x::Fresh) = print(io, sprint(show, m, x.n))
    struct SeamsOn; n::HTMX.Node; end
    Base.show(io::IO, m::MIME"text/markdown", x::SeamsOn) =
        HTMX.with_markdown_seams(() -> show(io, m, x.n), true)
    off(f) = HTMX.with_markdown_seams(f, false)
    go = h.a("go"; href="#t")
    # default: on, byte-identical to the seam output
    @test HTMX.markdown_seams() === true
    @test to_md(h.div("intro", h.section(h.p("x")))) == "intro\n\n---\n\nx\n\n\n"
    # off: a section or article is written as a div is
    @test off(HTMX.markdown_seams) === false
    @test HTMX.markdown_seams() === true
    for tag in (:section, :article)
        el = getproperty(h, tag)
        @test off(() -> to_md(h.div("intro", el(h.p("x"))))) == to_md(h.div("intro", h.div(h.p("x")))) ==
            "intro\n\nx\n\n"
        @test off(() -> to_md(h.div(el(h.p("a")), el(h.p("b"))))) == "a\n\nb\n\n"
    end
    @test off(() -> to_md(h.ul(h.li(h.section(h.p("a")))))) == to_md(h.ul(h.li(h.div(h.p("a")))))
    @test off(() -> to_md(h.header(h.section("T")))) == to_md(h.header(h.div("T"))) == "### T\n"
    @test off(() -> to_md(h.pre(h.section("x")))) == "```\nx\n```\n"
    # a linked id still goes on the opening heading, else on a fenced div; lang stays a fenced div
    @test off(() -> to_md(h.div(go, h.section(id="t")(h.h2(id="h")("Eins"))))) == "[go](#t)\n\n## Eins {#t}\n"
    @test off(() -> to_md(h.div(go, h.article(id="t")(h.h1("Eins"))))) == "[go](#t)\n\n# Eins {#t}\n"
    @test off(() -> to_md(h.div(go, h.section(id="t")(h.p("Text"), h.h2("Später"))))) ==
        "[go](#t)\n\n::: {#t}\n\nText\n\n## Später\n\n:::\n\n"
    @test off(() -> to_md(h.div(go, h.section(id="t", lang="en")(h.h2("One"))))) ==
        "[go](#t)\n\n::: {lang=\"en\"}\n\n## One {#t}\n\n:::\n\n"
    @test off(() -> to_md(h.article(h.section(id="t")(h.h2("Eins"), h.p("Text")), h.p(h.a("zu Eins"; href="#t"))))) ==
        "## Eins {#t}\nText\n\n[zu Eins](#t)\n\n"
    # an <hr> is an intended rule
    @test off(() -> to_md(h.div("text", h.hr(), "after"))) == "text\n\n---\nafter"
    # a fresh render inside a value's own show, and a spawned task, see the setting
    @test off(() -> to_md(Fresh(h.section(h.p("x"))))) == to_md(Fresh(h.div(h.p("x")))) == "x\n\n"
    @test off(() -> fetch(Threads.@spawn to_md(h.section(h.p("x"))))) == "x\n\n"
    # a nested with_markdown_seams(g, true) writes the seam again
    @test off(() -> HTMX.with_markdown_seams(() -> to_md(h.section(h.p("x"))), true)) == to_md(h.section(h.p("x")))
    @test off(() -> to_md(h.div("a", SeamsOn(h.section(h.p("x")))))) == "a\n\n---\n\nx\n\n\n"
    # the result of f is returned; HTML is untouched
    @test off(() -> 42) == 42
    @test off(() -> repr("text/html", h.section("x"))) == repr("text/html", h.section("x"))
end

"""
In a pipe table a linked id is an anchor at the start of a cell: a cell's own,
and a row's or table section's at its first cell. An id that no cell follows is
an anchor after the table. A linked table is a fenced div, which Quarto numbers
as a table when its id starts with `tbl-`.
"""
@testitem "markdown - linked ids in tables" setup=[HTMXTestHelpers] tags=[:unit, :markdown, :tables] begin
    go = h.a("go"; href="#t")
    linked(x) = to_md(h.div(go, x))
    @test linked(h.table(h.tr(h.th("a")), h.tr(h.td(id="t")("x")))) == "[go](#t)\n\n| a |\n| --- |\n| []{#t}x |\n\n"
    @test linked(h.table(h.tr(h.th("a"), h.th("b")), h.tr(id="t")(h.td("x"), h.td("y")))) ==
        "[go](#t)\n\n| a | b |\n| --- | --- |\n| []{#t}x | y |\n\n"
    @test linked(h.table(h.thead(h.tr(h.th("a"))), h.tbody(id="t")(h.tr(h.td("x"))))) ==
        "[go](#t)\n\n| a |\n| --- |\n| []{#t}x |\n\n"
    @test to_md(h.div(go, h.a("u"; href="#u"), h.table(h.tr(h.th("a")), h.tr(id="t")(h.td(id="u")("x"))))) ==
        "[go](#t)[u](#u)\n\n| a |\n| --- |\n| []{#t}\u200b[]{#u}x |\n\n"
    @test linked(h.table(h.tr(h.th("a")), h.tr(h.td(id="t", lang="en")("x")))) ==
        "[go](#t)\n\n| a |\n| --- |\n| []{#t}[x]{lang=\"en\"} |\n\n"
    @test to_md(h.div(h.a("p"; href="#a|b"), h.table(h.tr(h.th("a")), h.tr(h.td(id="a|b")("x"))))) ==
        "[p](#a|b)\n\n| a |\n| --- |\n| []{id=\"a\\|b\"}x |\n\n"
    @test linked(h.table(h.tr(h.th("a")), h.tfoot(id="t"))) == "[go](#t)\n\n| a |\n| --- |\n\n[]{#t}"
    @test to_md(h.div(h.a("t"; href="#tbl-x"), h.table(id="tbl-x")(h.tr(h.th("a")), h.tr(h.td("x"))))) ==
        "[t](#tbl-x)\n\n::: {#tbl-x}\n\n| a |\n| --- |\n| x |\n\n:::\n\n"
end

# ================================================================
# HXML (Hyperview) rendering
# ================================================================

"""
`navigator` and `nav-route` preserve the native Hyperview container shape,
including the default stack type, self-closing routes, and escaped URLs.
"""
@testitem "hxml - navigator and nav-route containers" setup=[HTMXTestHelpers] tags=[:unit, :hxml, :navigation] begin
    @test hxml(h.navigator(
        h.var"nav-route"(href="/hxml", id="home");
        id="root",
        type="stack",
    )) ==
        "<navigator id=\"root\" type=\"stack\"><nav-route id=\"home\" href=\"/hxml\" /></navigator>"
    @test hxml(h.var"nav-route"()) == "<nav-route />"
    @test hxml(h.navigator(; id="x")) ==
        "<navigator id=\"x\" type=\"stack\"></navigator>"
    @test hxml(h.navigator(
        h.var"nav-route"(href="/a", id="a"),
        h.var"nav-route"(href="/b", id="b");
        id="t",
        type="tab",
    )) ==
        "<navigator id=\"t\" type=\"tab\"><nav-route id=\"a\" href=\"/a\" /><nav-route id=\"b\" href=\"/b\" /></navigator>"
    @test hxml(h.var"nav-route"(href="/x?a=1&b=2")) ==
        "<nav-route href=\"/x?a=1&amp;b=2\" />"
end

"""
Explicit Hyperview behavior nodes cover the full action surface, and implicit
anchor navigation uses the same behavior emitter.
"""
@testitem "hxml - explicit behavior actions" setup=[HTMXTestHelpers] tags=[:unit, :hxml, :navigation] begin
    @test hxml(h.behavior(action="push", trigger="press", href="/x")) ==
        "<behavior trigger=\"press\" action=\"push\" href=\"/x\" />"
    @test hxml(h.behavior(action="back")) ==
        "<behavior trigger=\"press\" action=\"back\" />"
    @test hxml(h.behavior(action="navigate", href="/y", target="main")) ==
        "<behavior trigger=\"press\" action=\"navigate\" href=\"/y\" target=\"main\" />"
    @test hxml(h.behavior(
        action="replace-inner",
        trigger="load",
        href="/z",
        delay="500",
    )) ==
        "<behavior trigger=\"load\" action=\"replace-inner\" href=\"/z\" delay=\"500\" />"
    @test hxml(h.behavior(action="new", href="/modal", verb="POST")) ==
        "<behavior trigger=\"press\" action=\"new\" href=\"/modal\" verb=\"POST\" />"
    @test hxml(h.a("Home", href="/home")) ==
        "<text style=\"a\"><behavior trigger=\"press\" action=\"push\" href=\"/home\" />Home</text>"
end

"""
Every behavior attribute is XML-escaped, including explicit trigger, verb and
delay values and the trigger derived from an HTML node's hx-trigger attribute.
"""
@testitem "hxml - behavior attributes escape XML metacharacters" setup=[HTMXTestHelpers] tags=[:unit, :hxml, :navigation, :escaping] begin
    payload = "event\"&<>'"
    escaped = "event&quot;&amp;&lt;&gt;&apos;"
    @test hxml(h.behavior(; trigger=payload, action=payload, href=payload,
                          verb=payload, target=payload, delay=payload)) ==
        "<behavior trigger=\"$escaped\" action=\"$escaped\" href=\"$escaped\" " *
        "verb=\"$escaped\" target=\"$escaped\" delay=\"$escaped\" />"
    @test hxml(h.button("Go"; hx_get="/go", hx_trigger=payload)) ==
        "<text style=\"button\"><behavior trigger=\"$escaped\" " *
        "action=\"replace-inner\" href=\"/go\" />Go</text>"
    # Default GET and absent optional fields keep their existing omission rules.
    @test hxml(h.behavior(; verb="GET", delay=nothing)) ==
        "<behavior trigger=\"press\" action=\"push\" />"
end

"""
Embedded web content emits its own Hyperview element. Like images, it is a
direct view child, separating the bare-text runs on either side of it.
"""
@testitem "hxml - embedded web views stay outside text runs" setup=[HTMXTestHelpers] tags=[:unit, :hxml, :layout] begin
    for tag in (:iframe, :embed, :object)
        node = tag === :object ? h(tag; data="/doc?a=1&b=2") : h(tag; src="/doc?a=1&b=2")
        own = "<web-view style=\"web-view\" url=\"/doc?a=1&amp;b=2\" />"
        @test hxml(node) == own
        @test hxml(h.div(node)) == "<view style=\"div\">$own</view>"
        @test hxml(h.div("before", node, "after")) ==
            "<view style=\"div\"><text>before</text>$own<text>after</text></view>"
        @test hxml(h.div(node, node)) == "<view style=\"div\">$own$own</view>"
    end
end

"""
Representative navigation, behavior, link, and table output is balanced XML;
the local checker also rejects a mismatched closing tag.
"""
@testitem "hxml - emission is well formed" setup=[HTMXTestHelpers] tags=[:unit, :hxml, :xml] begin
    @test well_formed_xml(hxml(h.navigator(
        h.var"nav-route"(href="/hxml", id="home");
        id="root",
        type="stack",
    )))
    @test well_formed_xml(hxml(h.behavior(action="back")))
    @test well_formed_xml(hxml(h.a("Home", href="/home")))
    @test well_formed_xml(hxml(h.table(h.tr(h.th("A"), h.td("1")))))
    @test !well_formed_xml("<navigator><nav-route /></wrong>")
end

"""
The vendor HXML MIME is registered as text, so `repr` returns the same
String-shaped result callers receive for HTML and Markdown.
"""
@testitem "hxml - repr returns a String" setup=[HTMXTestHelpers] tags=[:unit, :hxml, :mime] begin
    rendered = repr("application/vnd.hyperview+xml", h.div())
    @test rendered isa String
    @test rendered == "<view style=\"div\"></view>"
end

"""
Class tokens retain their order, normalize Unicode whitespace and escape XML
metacharacters; empty classes add no separator after the semantic tag.
"""
@testitem "hxml - class tokens preserve whitespace and escaping" setup=[HTMXTestHelpers] tags=[:unit, :hxml] begin
    for cls in ("", " \t\n\u2003")
        @test hxml(h.div("x"; class=cls)) == "<view style=\"div\"><text>x</text></view>"
    end
    @test hxml(h.div("x"; class=" a\tb  c\n d\u2003e ")) ==
        "<view style=\"div a b c d e\"><text>x</text></view>"
    @test hxml(h.span("x"; class="a&b <q>")) ==
        "<text style=\"span a&amp;b &lt;q&gt;\">x</text>"
    @test hxml(Node(:div, Dict(:class => 42), ["x"])) ==
        "<view style=\"div 42\"><text>x</text></view>"
end

"""
HTMX emits a body fragment whose tag-first style ids and behaviors compose
into the consumer-owned `doc/screen/styles/body` envelope.
"""
@testitem "hxml - end-to-end consumer screen" setup=[HTMXTestHelpers] tags=[:integration, :hxml, :consumer] begin
    fragment = hxml(h.div(class="card")(
        h.h2("Invoice"),
        h.p(h.small("due "), h.code("2026-07-31")),
        h.ul(h.li(h.a("Open", href="/inv/1"))),
        h.button("Refresh"; hx_get="/inv/1/rows", hx_target="#content"),
    ))

    @test occursin("<view style=\"div card\">", fragment)
    @test occursin("<text style=\"h2\">Invoice</text>", fragment)
    @test occursin("<text style=\"small\">", fragment)
    @test occursin(
        "<behavior trigger=\"press\" action=\"push\" href=\"/inv/1\" />",
        fragment,
    )
    @test occursin(
        "action=\"replace-inner\" href=\"/inv/1/rows\" target=\"content\"",
        fragment,
    )

    dropped = hxml(h.div(style="color:red")("x"))
    @test !occursin("color:red", dropped)
    @test occursin("<view style=\"div\">", dropped)

    styles = "<styles>" *
        "<style id=\"div\" flexDirection=\"column\" />" *
        "<style id=\"card\" padding=\"16\" />" *
        "<style id=\"h2\" fontSize=\"20\" />" *
        "<style id=\"small\" color=\"gray\" />" *
        "<style id=\"code\" fontFamily=\"monospace\" />" *
        "<style id=\"ul\" /><style id=\"li\" />" *
        "<style id=\"a\" color=\"blue\" /><style id=\"button\" />" *
        "</styles>"
    doc = "<doc><screen>" * styles * "<body>" * fragment * "</body></screen></doc>"
    @test well_formed_xml(doc)
end

"""
Quotes in a literal are written as in any string macro, and interpolation and
escapes are those of an ordinary string.
"""
@testitem "@__str quotes and interpolation" setup=[HTMXTestHelpers] tags=[:unit, :hyperscript] begin
    x, id = 3, "menu"
    @test _"put \"hi\" into me".data == "put \"hi\" into me"
    @test _"""put "hi" into me""".data == "put \"hi\" into me"
    @test _"tail \"".data == "tail \""
    @test _"end\\".data == "end\\"
    @test _"add .a to #$id then log $(x + 1)".data == "add .a to #menu then log 4"
    @test _"""log "$(string("a", ')', "b"))" then log 'ü'""".data == "log \"a)b\" then log 'ü'"
    @test _"cost \$5\nnext".data == "cost \$5\nnext"
    @test _"".data == ""
    @test occursin("put &quot;hi&quot; into me\"", html(h.p(_"put \"hi\" into me")))
end

"""
`hx-trigger` lists events with filters and modifiers. Each becomes a behavior
with Hyperview's name for the event; only its delay carries over.
"""
@testitem "hxml - triggers and swaps with modifiers" setup=[HTMXTestHelpers] tags=[:unit, :hxml, :navigation] begin
    behaviors(; kw...) = [Dict(Symbol(m[1]) => m[2] for m in eachmatch(r"([\w-]+)=\"([^\"]*)\"", b.match))
                          for b in eachmatch(r"<behavior [^>]*/>", hxml(h.div("x"; hx_get="/g", kw...)))]
    triggers(t) = [(b[:trigger], get(b, :delay, nothing)) for b in behaviors(hx_trigger=t)]
    for (source, expected) in (
            "click" => [("press", nothing)], "" => [("press", nothing)],
            "every 2s" => [("interval", "2000")], "every 500ms" => [("interval", "500")],
            "load, every 1.5s [shown()]" => [("load", nothing), ("interval", "1500")],
            "click delay:500ms once" => [("press", "500")],
            "click[ctrlKey, f(a[0], 1)] delay:1s, refresh" => [("press", "1000"), ("refresh", nothing)],
            "revealed" => [("visible", nothing)], "intersect once threshold:0.5" => [("visible", nothing)])
        @test triggers(source) == expected
    end
    action(; kw...) = only(behaviors(; kw...))[:action]
    @test action(hx_swap="outerHTML swap:1s settle:2s") == action(hx_swap="outerHTML") == "replace"
    @test action(hx_swap="beforeend scroll:bottom") == "append"
    @test action(hx_push_url="false") == action() == "replace-inner"
    @test action(hx_push_url=true) == action(hx_push_url="/url") == "push"
end

"""
A `<switch>`'s `value` is its state, and `<option selected>` starts selected. A
form's request reaches its submit controls, through a nested form without one,
and ends with the form.
"""
@testitem "hxml - form state and requests" setup=[HTMXTestHelpers] tags=[:unit, :hxml, :forms] begin
    for type in ("checkbox", "radio")
        @test hxml(h.input(; type, name="a", value="7", checked=true)) ==
            "<switch style=\"switch\" name=\"a\" value=\"on\" />"
        @test hxml(h.input(; type, name="a", value="7", checked="false")) ==
            "<switch style=\"switch\" name=\"a\" />"
    end
    select = hxml(h.select(h.option("A"; value="a"), h.option("B"; value="b", selected=true); name="s"))
    @test occursin("value=\"b\" selected=\"true\"", select) && count("selected", select) == 1
    @test startswith(select, "<select-single ")
    @test startswith(hxml(h.select(h.option("A"); multiple=true)), "<select-multiple ")

    submits(node) = [m[1] for m in eachmatch(r"href=\"([^\"]*)\" verb=\"POST\"", hxml(node))]
    form = h.form(h.form(h.button("in")), h.form(h.button("own"); hx_post="/own"),
                  h.button("out"), h.input(type="submit"); hx_post="/p")
    @test submits(h.div(form, h.button("after"))) == ["/p", "/own", "/p", "/p"]
end

"""
HTML form inputs map to native Hyperview fields, including the required ISO
date label format, min/max bounds, keyboard hints, and secure passwords.
"""
@testitem "hxml - native form fields" setup=[HTMXTestHelpers] tags=[:unit, :hxml, :forms] begin
    @test hxml(h.input(type="date", name="due", value="2026-07-31")) ==
        "<date-field style=\"date-field\" name=\"due\" value=\"2026-07-31\" label-format=\"YYYY-MM-DD\" />"
    @test hxml(h.input(
        type="date",
        name="d",
        min="2026-01-01",
        max="2026-12-31",
    )) ==
        "<date-field style=\"date-field\" name=\"d\" label-format=\"YYYY-MM-DD\" min=\"2026-01-01\" max=\"2026-12-31\" />"
    @test hxml(h.input(type="email", name="e")) ==
        "<text-field style=\"text-field\" name=\"e\" keyboard-type=\"email-address\" />"
    @test hxml(h.input(type="number", name="n")) ==
        "<text-field style=\"text-field\" name=\"n\" keyboard-type=\"decimal-pad\" />"
    @test hxml(h.input(type="tel", name="p")) ==
        "<text-field style=\"text-field\" name=\"p\" keyboard-type=\"phone-pad\" />"
    @test hxml(h.input(type="url", name="u")) ==
        "<text-field style=\"text-field\" name=\"u\" keyboard-type=\"url\" />"
    @test hxml(h.input(type="password", name="pw")) ==
        "<text-field style=\"text-field\" name=\"pw\" secure-text=\"true\" />"
    @test hxml(h.input(type="text", name="q")) ==
        "<text-field style=\"text-field\" name=\"q\" />"
    @test hxml(h.input(type="checkbox", name="ok")) ==
        "<switch style=\"switch\" name=\"ok\" />"
    @test well_formed_xml(hxml(h.input(type="date", name="due", value="2026-07-31")))
end

"""
A view groups only bare inline text. Children that emit their own Hyperview
`text` elements remain direct siblings so flex layouts can distribute them.
"""
@testitem "hxml - views preserve self-text inline siblings" setup=[HTMXTestHelpers] tags=[:unit, :hxml, :layout] begin
    @test hxml(h.div(class="kv")(
        h.span(class="kv-label")("k"),
        h.span(class="kv-value")("v"),
    )) ==
        "<view style=\"div kv\"><text style=\"span kv-label\">k</text><text style=\"span kv-value\">v</text></view>"
    @test hxml(h.div(h.span("T"))) ==
        "<view style=\"div\"><text style=\"span\">T</text></view>"
    @test hxml(h.div("hello")) ==
        "<view style=\"div\"><text>hello</text></view>"
    @test hxml(h.div(h.time("2pm"), h.time("3pm"))) ==
        "<view style=\"div\"><text>2pm3pm</text></view>"
    @test hxml(h.p("Hello ", h.strong("world"), "!")) ==
        "<text style=\"p\">Hello <text style=\"strong\">world</text>!</text>"
    @test well_formed_xml(hxml(h.div(class="kv")(
        h.span(class="kv-label")("k"),
        h.span(class="kv-value")("v"),
    )))
end

"""
A non-`Node` child of a view is placed by its own HXML output: a wrapper that
writes a node's HXML sits exactly where that node would, instead of inside an
anonymous `<text>` run; text-valued children (numbers, `Raw`, text-only
wrappers) still join the run, and a value that writes nothing leaves no trace.
"""
@testitem "hxml - foreign view children are placed by their output" setup=[HTMXTestHelpers] tags=[:unit, :hxml, :layout] begin
    struct Forward
        node::Node
    end
    Base.show(io::IO, m::MIME"application/vnd.hyperview+xml", w::Forward) = show(io, m, w.node)
    struct Silent end
    Base.show(::IO, ::MIME"application/vnd.hyperview+xml", ::Silent) = nothing
    struct Gap end
    Base.show(io::IO, ::MIME"application/vnd.hyperview+xml", ::Gap) = print(io, " ")
    row(id) = h.tr(h.td(id); id)

    @test hxml(h.tbody(row("a"), Forward(row("b")))) == hxml(h.tbody(row("a"), row("b"))) ==
        "<view style=\"tbody\"><view id=\"a\" style=\"tr\"><view style=\"td\"><text>a</text></view></view>" *
        "<view id=\"b\" style=\"tr\"><view style=\"td\"><text>b</text></view></view></view>"
    @test hxml(h.div(Forward(h.span("k")), h.span("v"))) == hxml(h.div(h.span("k"), h.span("v")))
    @test hxml(h.div("lead ", Forward(h.div("card")), " tail")) ==
        "<view style=\"div\"><text>lead </text><view style=\"div\"><text>card</text></view><text> tail</text></view>"
    # text-valued children keep joining the run
    @test hxml(h.div("n=", 3, " items")) == "<view style=\"div\"><text>n=3 items</text></view>"
    @test hxml(h.div("x", Raw("<b>y</b>"))) == "<view style=\"div\"><text>x&lt;b&gt;y&lt;/b&gt;</text></view>"
    @test hxml(h.div("a ", Forward(h.time("t")), " b")) == "<view style=\"div\"><text>a t b</text></view>"
    @test hxml(h.div("a", Gap(), "b")) == "<view style=\"div\"><text>a b</text></view>"
    # empty output writes nothing, not even an empty run
    @test hxml(h.div("a", Silent(), "b")) == "<view style=\"div\"><text>ab</text></view>"
    @test hxml(h.tr(h.td("x"), Silent())) == "<view style=\"tr\"><view style=\"td\"><text>x</text></view></view>"
    @test well_formed_xml(hxml(h.tbody(row("a"), Forward(row("b")))))
    @test well_formed_xml(hxml(h.div("lead ", Forward(h.div("card")), " tail")))
end
