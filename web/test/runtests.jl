# julia --startup-file=no --project=web web/test/runtests.jl
using HTMXWeb, HTMXObjects, HTMX, Test

function fragment(path)
    response = HTMXObjects.dispatch(:GET, path; headers=["HX-Request" => "true"])
    @test response.status == 200
    @test !any(p -> lowercase(first(p)) == "x-htmxo-error-id", response.headers)
    String(response.body)
end

@testset "Home page features open gallery examples in place" begin
    html = fragment("/")
    plain = fragment("/?plain=1")
    for body in (html, plain)
        @test occursin("auto(x; wrap=identity)", body)
        @test !occursin("auto()", body)
    end
    x = h.p("Hello")
    @test auto(x; wrap=identity) == "<p>Hello</p>"
    @test count("id=\"feature-example\"", html) == 1
    @test count("hx-target=\"#feature-example\"", html) == 4
    for (id, marker) in (("node_composition", "banana"), ("hx_attributes", "hx_get"),
                         ("hyperscript", "on click toggle .open"), ("oob_swap", "live-counter"))
        path = "/entries/$id"
        @test occursin("href=\"$path\"", html)
        @test occursin("hx-get=\"$path\"", html)
        @test occursin("]($path)", plain)
        # A missing entry also returns 200, so check the example itself.
        @test occursin(marker, fragment(path))
        @test occursin(marker, fragment(path * "?plain=1"))
    end
end

function check_gallery()
    # The list comprehension in node_composition.jl used to add a new
    # anonymous function to HTMXWeb on each gallery and detail request.
    before = names(HTMXWeb; all=true)
    for suffix in ("", "?plain=1")
        gallery = fragment("/gallery" * suffix)
        entry = fragment("/entries/node_composition" * suffix)
        @test occursin("entries/node_composition", gallery)
        for body in (gallery, entry)
            @test occursin(isempty(suffix) ? "<li>banana</li>" : "- banana", body)
            @test occursin("h.ul([h.li(it) for it in items])", body)
        end
    end
    @test isempty(setdiff(names(HTMXWeb; all=true), before))
end

@testset "Gallery examples are loaded once" begin
    check_gallery()
end

# The kind and the name come from the URL. An encoded slash stays inside its
# segment, so each of them can hold a whole path.
function check_source_viewer()
    source(kind, name) = "/src_file/" * join(HTMXObjects.HTTP.escapeuri.((kind, name)), "/")
    @test occursin("module HTMX", fragment(source("src", "HTMX.jl")))
    @test occursin("@testitem", fragment(source("test", "items.jl")))
    mktempdir() do dir
        file = joinpath(dir, "outside.jl")
        write(file, "outside_the_listing = 1")
        up = relpath(file, joinpath(pkgdir(HTMX), "src"))
        for (kind, name) in (("src", file), ("src", up), (dir, "outside.jl"),
                             ("src", "../Project.toml"), ("docs", "make.jl"), ("src", "missing.jl"))
            response = HTMXObjects.dispatch(:GET, source(kind, name))
            body = String(response.body)
            @test response.status == 404
            @test !occursin("outside_the_listing", body)
            @test !occursin("27f3e1ef-6ef8-44dc-9e9a-2fb23ed44e83", body)
        end
    end
end

@testset "The source viewer serves only the files it lists" begin
    check_source_viewer()
end
