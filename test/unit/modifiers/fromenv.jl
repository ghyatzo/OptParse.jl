struct ChangingEnvInteger <: OptParse.AbstractValueParser{Int, OptParse.IntegerValError}
    key::String
    calls::Base.RefValue{Int}
end

OptParse.metavar(::ChangingEnvInteger) = "INTEGER"

function (p::ChangingEnvInteger)(input::AbstractString)
    p.calls[] += 1
    ENV[p.key] = "11"
    return integer()(input)
end

let key = "OPTPARSE_TEST_FROMENV"
    Base.withenv(key => "9") do
        calls = Ref(0)
        field = fromenv(option("-t", ChangingEnvInteger(key, calls)), key)
        @test parse_ok(record(; count = field), String[]) == (count = 9,)
        @test calls[] == 1
    end

    option_parser = option("-t", integer(; min = 1)) |> fromenv(key)
    fallback = option_parser |> default(20)
    arg_parser = fromenv(arg(str()), key)
    parser = record((; count = option_parser, input = arg_parser))

    Base.withenv(key => nothing) do
        @test optparse(option_parser |> OptParse.help("count") |> default(20), String[]) == 20
        @test optparse(fallback |> default(30), String[]) == 20
        @test optparse(fallback, String[]) == 20
        @test optparse(fallback, ["--"]) == 20
        @test occursin("Environment variable $key is not set", render_fail(parser, String[]))
        @test occursin("Environment variable $key is not set", render_fail(option_parser, String[]))
        @test optparse(option_parser, ["-t", "3"]) == 3
        @test occursin("[env: $key]", generate_help(option_parser, String[]))
        @test occursin("[env: $key]", generate_help(parser, String[]))
    end

    selected = Base.withenv(key => "9") do
        OptParse.resolve(fallback, fallback.initialState)
    end
    Base.withenv(key => "changed") do
        @test unwrap(OptParse.complete(fallback, unwrap(selected))) == 9
    end

    Base.withenv(key => "7") do
        @test optparse(fallback, String[]) == 7
        @test optparse(fallback, ["-t", "3"]) == 3
        @test render_fail(fallback, ["-t", "abc"]) == render_fail(option_parser, ["-t", "abc"])
        @test optparse(option_parser, String[]) == 7
        @test optparse(option_parser, ["--"]) == 7
        @test optparse(option_parser, ["-t", "3"]) == 3
        @test !occursin(key, render_fail(option_parser, ["-t", "abc"]))
        @test !occursin(key, render_fail(option_parser, ["-t"]))
        @test optparse(parser, String[]) == (count = 7, input = "7")
    end

    for value in ("abc", "0")
        Base.withenv(key => value) do
            @test occursin("Invalid value for environment variable $key", render_fail(parser, String[]))
            @test occursin("Invalid value for environment variable $key", render_fail(fallback, String[]))
            @test occursin("Invalid value for environment variable $key", render_fail(option_parser, String[]))
            @test optparse(option_parser, ["-t", "3"]) == 3
        end
    end

    Base.withenv(key => "--literal value") do
        @test optparse(arg_parser, String[]) == "--literal value"
        @test optparse(arg_parser, ["--"]) == "--literal value"
        @test optparse(arg_parser, ["given"]) == "given"
    end
end
