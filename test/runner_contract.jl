# Run directly in the package's resolved test environment:
# julia --startup-file=no --project=<test-env> test/runner_contract.jl
# Each child uses the real runner with a tiny, isolated discovery tree.
using Test

@testset "HTMX test runner contract" begin
    mktempdir() do root
        mkpath(joinpath(root, "test"))
        write(joinpath(root, "Project.toml"), "name = \"RunnerFixture\"\n")
        runner = joinpath(root, "test", "runtests.jl")
        cp(joinpath(@__DIR__, "runtests.jl"), runner)

        function fixture(file, name, tag, marker; succeeds=true)
            write(joinpath(root, "test", file), """
                using TestItemRunner
                @testitem $(repr(name)) tags=[:$tag] default_imports=false begin
                    using Test
                    println($(repr("BODY|" * marker)))
                    @test $succeeds
                end
                """)
        end
        fixture("a.jl", "shared name", "alpha", "a")
        fixture("b.jl", "shared name", "beta", "b")
        fixture("c.jl", "other name", "alpha", "c")
        a = "test/a.jl::shared name"
        b = "test/b.jl::shared name"
        c = "test/c.jl::other name"
        exact(key) = "--htmxo-test=" * key

        function invoke(args...)
            output = IOBuffer()
            command = `$(Base.julia_cmd()) --startup-file=no --project=$(dirname(Base.active_project())) $runner $args`
            process = run(pipeline(ignorestatus(command); stdout=output, stderr=output))
            text = String(take!(output))
            bodies = [m.captures[1] for m in eachmatch(r"(?m)^BODY\|([^\r\n]+)", text)]
            catalog = filter(line -> startswith(line, "test/") && occursin("::", line), split(text, '\n'))
            return (; code=process.exitcode, text, bodies, catalog)
        end
        function selected(expected, args...)
            result = invoke(args...)
            @test result.code == 0
            @test sort(result.bodies) == sort(expected)
            result
        end
        function rejected(message, args...)
            result = invoke(args...)
            @test result.code != 0
            @test occursin(message, result.text)
            result
        end

        selected(["a", "b", "c"])
        selected(["a"], exact(a))
        selected(["a", "b"], exact(a), exact(b), exact(a))
        selected(["a"], "--htmxo-test", a)
        selected(["a"], exact(replace(a, '/' => '\\')))
        selected(["a", "b"], "--name=shared name")
        selected(["a", "b", "c"], "--name=shared name", "--name=other name")
        selected(["a", "c"], "--tag=alpha")
        selected(["a", "b", "c"], "--tag=alpha", "--tag=beta")
        selected(["b"], "--file=test\\b.jl")
        selected(["a", "b"], "--file=test/a.jl", "--file=test/b.jl")
        selected(["a"], exact(a), exact(b), "--name=shared name", "--tag=alpha", "--file=test/a.jl")

        catalog = selected(String[], "--list")
        @test catalog.catalog == [a, b, c]
        catalog = selected(String[], "--list", exact(b), exact(a), exact(a), "--tag=alpha")
        @test catalog.catalog == [a]

        rejected("unknown item key", exact("test/absent.jl::shared name"))
        mixed = rejected("unknown item key", exact(a), exact("test/a.jl::missing"))
        @test mixed.bodies == ["a"] # Validation preserves the existing post-run ordering.
        rejected("unknown item key", "--list", exact(a), exact("test/a.jl::missing"))
        rejected("Unknown name selection", "--name=missing")
        rejected("Unknown tag selection", "--tag=missing")
        rejected("Unknown file selection", "--file=test/missing.jl")
        rejected("matched zero tests", exact(a), "--tag=beta")
        rejected("matched zero tests", "--name=other name", "--tag=beta")
        rejected("matched zero tests", "--list", exact(a), "--tag=beta")
        rejected("nonempty file::name", "--htmxo-test=")
        rejected("nonempty file::name", "--htmxo-test=malformed")
        rejected("missing file::name", "--htmxo-test")

        # A fresh child must load source edits, including diagnostic failures.
        fixture("a.jl", "shared name", "alpha", "edited")
        selected(["edited"], exact(a))
        fixture("a.jl", "shared name", "alpha", "intentional failure"; succeeds=false)
        failure = rejected("Test Failed", exact(a))
        @test failure.bodies == ["intentional failure"]
        @test occursin("a.jl", failure.text)
        @test selected(String[], "--list", exact(a)).catalog == [a]
    end
end
