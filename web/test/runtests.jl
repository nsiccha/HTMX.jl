# julia --startup-file=no --project=web web/test/runtests.jl
using HTMXWeb, HTMXObjects, Test

function fragment(path)
    response = HTMXObjects.dispatch(:GET, path; headers=["HX-Request" => "true"])
    @test response.status == 200
    @test !any(p -> lowercase(first(p)) == "x-htmxo-error-id", response.headers)
    String(response.body)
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
