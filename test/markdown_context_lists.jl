using TestItemRunner

"""
Foreign Markdown shows may add IOContext properties without resetting the
document's paragraph, list, language, table-cell or linked-id state.
"""
@testitem "markdown - IOContext preserves the active rendering state" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    struct Wrap
        content
    end
    Base.show(io::IO, m::MIME"text/markdown", w::Wrap) =
        show(IOContext(io, :label => "inner"), m, w.content)
    struct Two end
    Base.show(io::IO, m::MIME"text/markdown", ::Two) =
        (io = IOContext(io, :label => "inner"); print(io, "label"); show(io, m, h.p("x")))
    @test to_md(h.div("text", h.p("x"))) == "text\n\nx\n\n"
    @test to_md(h.div("text", Wrap(h.p("x")))) == "text\n\nx\n\n"
    @test to_md(h.div(Two())) == "label\n\nx\n\n"

    struct Properties end
    Base.show(io::IO, ::MIME"text/markdown", ::Properties) =
        print(io, get(io, :label, "missing"), "/", get(io, :inherited, "missing"))
    node = h.div(Wrap(h.span(Properties())), Properties())
    @test sprint(show, MIME"text/markdown"(), node;
                 context=(:label => "outer", :inherited => "kept")) == "inner/keptouter/kept"
    @test sprint(show, MIME"text/markdown"(), Wrap(h.span(Properties(); lang="en"));
                 context=(:inherited => "kept",)) == "[inner/kept]{lang=\"en\"}"
    @test sprint(show, MIME"text/markdown"(), Wrap(h.header(Properties()));
                 context=(:inherited => "kept",)) == "### inner/kept\n"
    for outer in (c -> h.ul(h.li("a", c, "tail")),
                  c -> h.a("a", c; href="/"),
                  c -> h.div("a", c; lang="de"),
                  c -> h.table(h.tr(h.th("H")), h.tr(h.td("a", c)))),
        inner in (h.span("b", h.br(), "c"), h.p("b"), h.div(h.div("b"), h.div("c")))
        @test to_md(outer(Wrap(inner))) == to_md(outer(inner))
    end
    @test to_md(h.div(h.div("a"), Wrap(h.div(" ", h.h2("B"))))) == "a\n\n## B\n"

    struct Linked
        calls::Base.RefValue{Int}
    end
    Base.show(io::IO, m::MIME"text/markdown", x::Linked) =
        (x.calls[] += 1; show(IOContext(io, :label => "link"), m, h.a("go"; href="#target")))
    calls = Ref(0)
    text = to_md(h.div(h.h2("T"; id="target"), Wrap(h.span(Linked(calls)))))
    @test text == "## T {#target}\n[go](#target)"
    @test calls[] == 2
end

"""
Continuation paragraphs, hard breaks and nested lists remain children of their
list item. The content column follows the actual marker, including 9. -> 10.
Foreign shows run live and can split writes anywhere, including UTF-8 bytes.
"""
@testitem "markdown - list continuations remain inside their item" setup=[HTMXTestHelpers] tags=[:unit, :markdown] begin
    import Markdown
    for block in (h.p, h.div)
        text = to_md(h.ul(h.li(block("a"), block("b"))))
        list = only(Markdown.parse(text).content)
        @test list isa Markdown.List
        item = only(list.items)
        @test length(item) == 2
        @test [only(p.content) for p in item] == ["a", "b"]
        @test occursin("\n\n  b", text)
    end
    @test to_md(h.ul(h.li("a", h.br(), "b"), h.li("c"))) == "- a\\\n  b\n- c\n"
    parsed = Markdown.parse(to_md(h.ul(h.li("a", h.br(), "b"))))
    item = only(only(parsed.content).items)
    @test length(item) == 1
    @test only(item).content[2] isa Markdown.LineBreak
    @test only(item).content[end] == "b"

    node = h.ol(start=9)(h.li("a", h.ul(h.li("b", h.ul(h.li("c")))), "d"),
                        h.li(h.div("e"), h.div("f")))
    text = to_md(node)
    @test occursin("\n   - b\n\n     - c", text)
    @test occursin("10. e\n\n    f", text)
    list = only(Markdown.parse(text).content)
    @test list.ordered == 9
    @test length(list.items) == 2
    @test list.items[1][2] isa Markdown.List
    @test only(list.items[1][2].items)[2] isa Markdown.List
    @test only(list.items[1][end].content) == "d"
    @test [only(p.content) for p in list.items[2]] == ["e", "f"]

    struct Chunks
        text::String
        bytes::Bool
        calls::Base.RefValue{Int}
    end
    function Base.show(io::IO, ::MIME"text/markdown", x::Chunks)
        x.calls[] += 1
        if x.bytes
            foreach(b -> write(io, b), codeunits(x.text))
        else
            write(io, x.text)
        end
    end
    for bytes in (false, true)
        calls = Ref(0)
        local text = to_md(h.ul(h.li(Chunks("α\n\nβ\n", bytes, calls)), h.li("tail")))
        @test text == "- α\n\n  β\n- tail\n"
        @test calls[] == 1
        @test length(only(Markdown.parse(text).content).items) == 2
    end
    for block in (h.blockquote("quote"), h.pre(h.code("x\ny")), h.h2("H"))
        local list = only(Markdown.parse(to_md(h.ul(h.li("intro", block), h.li("tail")))).content)
        @test length(list.items) == 2
        @test length(first(list.items)) == 2
    end
    @test to_md(h.div(h.ul(h.li("a", h.br(), "b")), "tail")) == "- a\\\n  b\n\ntail"
    @test to_md(h.ul(h.li(), h.li("b"))) == "- \n- b\n"
end
