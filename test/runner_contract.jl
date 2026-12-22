# Run directly in the package's resolved test environment:
# julia --startup-file=no --project=<test-env> test/runner_contract.jl
# Each child uses the real runner with a tiny, isolated discovery tree. The
# arguments are SelectiveTests' own and tested there; this checks what
# `runtests.jl` passes on: the package's root and its flag for exact keys.
using Test

@testset "HTMX test runner contract" begin
    mktempdir() do root
        mkpath(joinpath(root, "test"))
        write(joinpath(root, "Project.toml"), "name = \"RunnerFixture\"\n")
        runner = joinpath(root, "test", "runtests.jl")
        cp(joinpath(@__DIR__, "runtests.jl"), runner)
        for name in ("a", "b")
            write(joinpath(root, "test", "$name.jl"), """
                using TestItemRunner
                @testitem "shared name" default_imports=false begin
                    println("BODY|$name")
                end
                """)
        end

        function invoke(args...)
            output = IOBuffer()
            command = `$(Base.julia_cmd()) --startup-file=no --project=$(dirname(Base.active_project())) $runner $args`
            process = run(pipeline(ignorestatus(command); stdout=output, stderr=output))
            text = String(take!(output))
            (; ok=success(process), text, bodies=[m[1] for m in eachmatch(r"(?m)^BODY\|(\w+)", text)])
        end

        everything = invoke()
        @test everything.ok && sort(everything.bodies) == ["a", "b"]
        one = invoke("--htmxo-test=test/b.jl::shared name")
        @test one.ok && one.bodies == ["b"]
        refused = invoke("--htmxo-test=test/b.jl::shared name", "--htmxo-test=test/absent.jl::shared name")
        @test !refused.ok && isempty(refused.bodies) && occursin("SelectiveTests: ", refused.text)
    end
end
