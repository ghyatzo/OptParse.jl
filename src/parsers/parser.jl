@sum_type Resolved{S, D} <: SumResults.AbstractResult{S, D} :hidden begin
    Ok{S}(::S)
    Err{D}(::D)
end

SumResults.is_error(r::Resolved) = @cases r begin
    Ok => false
    Err => true
end

function SumResults.unwrap(r::Resolved{S, D})::S where {S, D}
    @cases r begin
        Ok(state) => state
        Err => throw(ArgumentError("unwrap called on an Err resolution"))
    end
end

function SumResults.unwrap_error(r::Resolved{S, D})::D where {S, D}
    @cases r begin
        Ok => throw(ArgumentError("unwrap_error called on an Ok resolution"))
        Err(diagnostic) => diagnostic
    end
end

"""
    resolve(parser, state)

Select the state for completion. The default method keeps the supplied state.
Return `Resolved'.Err(diagnostic)` only when an outer parser can supply a fallback.
Invalid input is resolved: completion must report its error.
"""
resolve(::AbstractParser, st) = Resolved'.Ok(st)

# Static composition stores each outcome in this declared Resolved type.
resolution_t(::Type{P}) where {P <: AbstractParser} = Resolved{state_t(P), SumTypes.Uninit}
resolved_state_t(::Type{Resolved{S, D}}) where {S, D} = S

@inline resolve_and_complete(p, st) = finish_resolution(p, resolve(p, st))

@inline function finish_resolution(p::AbstractParser{T, E}, r::Resolved) where {T, E}
    is_error(r) && return Result{T, E}'.Err(unwrap_error(r))
    return complete(p, unwrap(r))::Result{T, E}
end

@static if juliac
    struct ResolvedTupleFields{T <: Tuple}
        fields::T
    end

    @generated function _resolved_fields_t(::Type{P}) where {P}
        types = [:(resolution_t($child)) for child in fieldtypes(P)]
        tuple_type = :(Tuple{$(types...)})
        return P <: NamedTuple ? :(NamedTuple{$(QuoteNode(fieldnames(P))), $tuple_type}) : :(ResolvedTupleFields{$tuple_type})
    end

    @generated function resolve_fields(parsers::P, state, ::Type{E}) where {P, E}
        n = fieldcount(P)
        slots = [gensym(:field) for _ in 1:n]
        fields_type = :(_resolved_fields_t($P))
        result_type = :(Resolved{$fields_type, $E})
        payload = :($fields_type(($(slots...),)))

        body = Expr(:block)
        for i in 1:n
            child_type = fieldtype(P, i)
            push!(body.args, :($(slots[i]) = convert(resolution_t($child_type), resolve(parsers[$i], state[$i]))))
        end
        if n > 0
            absent = reduce((a, b) -> :($a && $b), [:(is_error($slot)) for slot in slots])
            push!(body.args, :($absent && return $result_type'.Err(unwrap_error($(slots[1])))))
        end
        push!(body.args, :(return $result_type'.Ok($payload)))
        return body
    end
else
    function resolve_fields(parsers, state, ::Type)
        fields = map(resolve, parsers, state)
        if !isempty(fields) && all(is_error, fields)
            return Resolved'.Err(unwrap_error(first(fields)))
        end
        return Resolved'.Ok(fields)
    end
end

struct OverlayContext
    info::HelpInfo
end

helpinfo(rt::OverlayContext) = rt.info

root_overlay_context() = OverlayContext(HelpInfo())

node_helpinfo(rt::OverlayContext) = rt.info

with_helpinfo(ctx::OverlayContext, info::HelpInfo) =
    @set ctx.info = merge_helpinfo(ctx.info, info)

# the help information is Node local, not inherited.
descend_child(ctx::OverlayContext) =
    OverlayContext(HelpInfo())


# ═══════════════════════════════════════════════════════════════════════════════
# Interface validation
#
# AbstractParser subtypes must implement:
#   parse(p, ctx::Context{S}) → InnerResult{S}
#   resolve(p, state::S) → Resolved (identity selection by default)
#   complete(p, selected_state) → Result{T, E}
#   usage(p) → UsageNode
#   helpentries(p, rt::OverlayContext) → Vector{HelpEntry}
#   focused_helpdoc(p, ctx::Context, prefix::Vector{String}, rt::OverlayContext) → HelpDoc
#
# AbstractValueParser subtypes must implement:
#   (v)(input::String) → Result{T, E}
#
# AbstractParseError subtypes must implement:
#   render_error(io::IO, err) → Nothing
# ═══════════════════════════════════════════════════════════════════════════════

"""
    validate(p::AbstractParser)

Check that a parser correctly implements the `AbstractParser` interface.

Verifies that the concrete type has methods for `parse`, `resolve`, `complete`, `usage`,
`helpentries`, and `focused_helpdoc` with the expected signatures.

Throws an error listing any missing methods.
"""
function validate(p::AbstractParser)
    T, E, S = val_t(p), err_t(p), state_t(p)
    P = typeof(p)
    missing_methods = String[]

    hasmethod(parse, Tuple{P, Context{S}}) ||
        push!(missing_methods, "parse(::$P, ::Context{$S})")
    hasmethod(resolve, Tuple{P, S}) ||
        push!(missing_methods, "resolve(::$P, ::$S)")
    isempty(methods(complete, Tuple{P, Any})) &&
        push!(missing_methods, "complete(::$P, selected_state)")
    hasmethod(usage, Tuple{P}) ||
        push!(missing_methods, "usage(::$P)")
    hasmethod(helpentries, Tuple{P, OverlayContext}) ||
        push!(missing_methods, "helpentries(::$P, ::OverlayContext)")
    hasmethod(focused_helpdoc, Tuple{P, Context{S}, Vector{String}, OverlayContext}) ||
        push!(missing_methods, "focused_helpdoc(::$P, ::Context{$S}, ::Vector{String}, ::OverlayContext)")

    if !isempty(missing_methods)
        error(
            "$P is missing the following interface methods:\n" *
            join(("  • " * m for m in missing_methods), "\n")
        )
    end
    return nothing
end

"""
    validate(::Type{E}) where {E <: AbstractParseError}

Check that an error type correctly implements the `AbstractParseError` interface.

Verifies that `render_error(::IO, ::E)` is defined.
"""
function validate(::Type{E}) where {E <: AbstractParseError}
    hasmethod(render_error, Tuple{IO, E}) ||
        error("$E must implement `render_error(io::IO, err::$E)`")
    return nothing
end


include("valueparsers/valueparsers.jl")
include("primitives/primitives.jl")
include("constructors/constructors.jl")
include("modifiers/modifiers.jl")

# modifiers

## Default

"""
    default(p::AbstractParser, value)
    default(value)

Modifier that provides a default value for a parser when it fails to match or is not present
in the command-line arguments.

# Arguments
- `p::AbstractParser`: The parser to apply the default value to
- `value`: The default value to return if parsing fails (can be any type)

# Returns
A modified parser that returns `value` if the original parser fails to match.

# Examples
```jldoctest
julia> using OptParse

julia> # Parser with explicit default
       p = default(option("-p", "--port", integer()), 8080);

julia> result = optparse(p, String[]);

julia> result
8080

julia> result = optparse(p, ["--port", "3000"]);

julia> result
3000

julia> # Curried version for pipeline composition
       p = option("-p", "--port", integer()) |> default(8080);

julia> result = optparse(p, String[]);

julia> result
8080
```

# See Also
- [`optional`](@ref): Convenience wrapper using `nothing` as default
"""
function default end

default(p::AbstractParser, value) = ModWithDefault(p, value)
default(value) = (p::AbstractParser) -> default(p, value)

"""
    fromenv(parser, envvar)
    fromenv(envvar)

Use the environment variable `envvar` when an option or positional argument
is absent from the command line. The same value parser validates both sources.
An unset variable or an invalid value is a parse error. A supplied command-line
value takes precedence, even when it is invalid.

For example, `option("-t", integer()) |> fromenv("TEST")`.
"""
function fromenv end

# An environment fallback parses one value token (#26).
fromenv(p::Union{ArgOption, ArgArgument}, envvar::AbstractString) = ModFromEnv(p, envvar)
fromenv(envvar::AbstractString) = p -> fromenv(p, envvar)

## Optional

"""
    optional(p::AbstractParser)

Modifier that makes a parser optional, returning `nothing` if the parser fails to match.

Transforms a parser returning type `T` into a parser returning `Union{Nothing, T}`.
This is equivalent to `default(p, nothing)` and is mainly provided as a convenience wrapper.

# Arguments
- `p::AbstractParser`: The parser to make optional

# Returns
A modified parser that returns `nothing` if parsing fails, or the parsed value otherwise.

# Examples
```jldoctest
julia> using OptParse

julia> # Optional option - returns parsed value or nothing
       port = optional(option("-p", "--port", integer()));

julia> result = optparse(port, String[]);

julia> result === nothing
true

julia> result = optparse(port, ["-p", "8080"]);

julia> result
8080
```

# See Also
- [`default`](@ref): More general modifier with custom defaults
"""
function optional end

optional(p::AbstractParser) = default(p, nothing)
optional() = default(nothing)

## Repeated

"""
    repeated(p::AbstractParser; min=0, max=typemax(Int))
    repeated(; min=0, max=typemax(Int))
    many(p::AbstractParser; max=typemax(Int))
    many(; max=typemax(Int))
    many1(p::AbstractParser; max=typemax(Int))
    many1(; max=typemax(Int))

Modifiers that allow a parser to match repeatedly, collecting results in a vector.

Use `many` for zero or more matches, `many1` for one or more matches, and
`repeated` when you need explicit `min` or `max` bounds.

# Arguments
- `p::AbstractParser`: The parser to match repeatedly

# Keywords
- `min::Int`: The minimum amount of times this parser must match
- `max::Int`: The maximum amount of times this parser can match

# Returns
A parser that returns a vector of values, where each value is a successful match of the
original parser.

# Examples
```jldoctest
julia> using OptParse

julia> # Zero or more arguments (e.g., `add pkg1 pkg2 pkg3`)
       packages = many(arg(str("PACKAGE")));

julia> result = optparse(packages, ["pkg1", "pkg2", "pkg3"]);

julia> result
3-element Vector{String}:
 "pkg1"
 "pkg2"
 "pkg3"

julia> # Zero or more switches for verbosity levels (e.g., `-v -v -v`)
       verbosity = many(switch("-v"));

julia> result = optparse(verbosity, ["-v", "-v", "-v"]);

julia> length(result)
3

julia> # One or more arguments
       files = many1(arg(str("FILE")));

julia> optparse(files, ["README.md"])
1-element Vector{String}:
 "README.md"

julia> # Explicit bounds
       includes = repeated(option("-I", str()); min = 1, max = 3);

julia> result = optparse(includes, ["-I", "/usr/include", "-I", "/opt/include"]);

julia> result
2-element Vector{String}:
 "/usr/include"
 "/opt/include"
```

# Notes
- Returns an empty vector if no matches are found (unless combined with other modifiers)
- The order of matches is preserved
- Can be combined with other modifiers like `default`
"""
function repeated end

"""
    many(p::AbstractParser; max=typemax(Int))
    many(; max=typemax(Int))

Zero-or-more repetition modifier.

This is equivalent to `repeated(p; min = 0, max)`.

# See Also
- [`many1`](@ref): One-or-more repetition
- [`repeated`](@ref): General bounded repetition
"""
function many end

"""
    many1(p::AbstractParser; max=typemax(Int))
    many1(; max=typemax(Int))

One-or-more repetition modifier.

This is equivalent to `repeated(p; min = 1, max)`.

# See Also
- [`many`](@ref): Zero-or-more repetition
- [`repeated`](@ref): General bounded repetition
"""
function many1 end

repeated(p::AbstractParser; kw...) = ModMultiple(p; kw...)
repeated(; kw...) = (p::AbstractParser) -> repeated(p; kw...)

many(p::AbstractParser; max::Integer = typemax(Int)) = repeated(p; min = 0, max)
many(; max::Integer = typemax(Int)) = (p::AbstractParser) -> many(p; max)

many1(p::AbstractParser; max::Integer = typemax(Int)) = repeated(p; min = 1, max)
many1(; max::Integer = typemax(Int)) = (p::AbstractParser) -> many1(p; max)

## Help Information

"""
    help(p::AbstractParser, brief="", description="", footer=""; hidden=false)
    help(brief="", description="", footer=""; hidden=false)

Attach help information to a parser without changing parsing semantics.

`help(...)` can be used either directly or as a pipeline modifier. The information
is consumed by usage and help generation; `parse` and `complete` delegate to the
wrapped parser unchanged.

This is the main way to annotate parsers with user-facing prose. The same parser
tree still defines CLI behavior; `help(...)` only enriches that tree with
documentation.

Inside [`@parser`](@ref) structs, the `@description` and `@footer` markers
provide a shorthand for `help(parser; description=...)` and
`help(parser; footer=...)` respectively, and bare strings before a field
assignment are lowered to `help(field_parser, "...")` for that field's brief.

# Arguments
- `p::AbstractParser`: The parser to annotate
- `brief::String`: Short one-line summary
- `description::String`: Longer help text
- `footer::String`: Footer or epilog text

# Keywords
- `hidden::Bool`: Hide this parser from usage/help output when `true`

# Examples
```jldoctest
julia> using OptParse

julia> parser = record(;
           host = option("--host", str("HOST")) |> help("Host", "Hostname to bind"),
           verbose = flag("-v", "--verbose") |> help("Verbose", "Enable verbose logging"),
       );

julia> result = optparse(parser, ["--host", "localhost", "-v"]);

julia> (result.host, result.verbose)
("localhost", true)
```

# See Also
- [`hidden`](@ref): Convenience modifier for hidden parsers
- [`@parser`](@ref): Macro that provides `@description`/`@footer` shorthand
"""
function help end

function help(
        p::AbstractParser;
        hidden::Bool = false,
        brief::AbstractString = "",
        description::AbstractString = "",
        footer::AbstractString = "",
    )
    info = HelpInfo(; brief = String(brief), description = String(description), footer = String(footer), hidden)

    return ModHelp(p, info)
end

help(
    p::AbstractParser,
    brief::AbstractString;
    hidden::Bool = false,
    description::AbstractString = "",
    footer::AbstractString = "",
) = help(p; hidden, brief, description, footer)

help(
    p::AbstractParser,
    brief::AbstractString,
    description::AbstractString;
    hidden::Bool = false,
    footer::AbstractString = "",
) = help(p; hidden, brief, description, footer)

help(
    p::AbstractParser,
    brief::AbstractString,
    description::AbstractString,
    footer::AbstractString;
    hidden::Bool = false,
) = help(p; hidden, brief, description, footer)

help(; kw...) = (p::AbstractParser) -> help(p; kw...)
help(brief::AbstractString; kw...) = (p::AbstractParser) -> help(p, brief; kw...)
help(brief::AbstractString, description::AbstractString; kw...) =
    (p::AbstractParser) -> help(p, brief, description; kw...)
help(brief::AbstractString, description::AbstractString, footer::AbstractString; kw...) =
    (p::AbstractParser) -> help(p, brief, description, footer; kw...)

"""
    hidden(p::AbstractParser)
    hidden()

Hide a parser from usage/help output without changing parsing semantics.

This is equivalent to `help(p; hidden=true)` and supports pipeline style via
`hidden()`. Hidden parsers still participate in parsing and still contribute
their values to the final result.

# Examples
```jldoctest
julia> using OptParse

julia> parser = record(; debug = flag("--debug") |> hidden(), file = arg(str("FILE")));

julia> optparse(parser, ["--debug", "input.txt"]).debug
true

julia> OptParse.render_usage(OptParse.usage(parser))
"<FILE>"
```

# See Also
- [`help`](@ref): General help information modifier
"""
function hidden end

hidden(p::AbstractParser) = help(p; hidden = true)
hidden() = (p::AbstractParser) -> hidden(p)

"""
    construct(::Type{T}, parser)
    construct(::Type{T})(parser)
    construct(::Type{T}, record_fields::NamedTuple)
    construct(::Type{T}, sequence_fields::Tuple)

Wrap a parser and construct values of type `T` from its completed result using
`StructUtils.make`.

`construct` is intended for child parsers that complete to record-like or
sequence-like values, most commonly [`record`](@ref) and [`sequence`](@ref).
Parsing delegates to the wrapped parser unchanged; type construction happens in
the `complete` phase.

# Examples
```jldoctest
julia> using OptParse

julia> struct Config
           host::String
           port::Int
       end

julia> parser = construct(Config, (
           host = option("--host", str("HOST")),
           port = option("--port", integer("PORT")),
       ));

julia> optparse(parser, ["--host", "localhost", "--port", "8080"])
Config("localhost", 8080)
```

# See Also
- [`record`](@ref)
- [`sequence`](@ref)
- [`construct_exact`](@ref)
"""
function construct end

construct(::Type{T}, p::AbstractParser) where {T} = ModConstruct(p, T)
construct(::Type{T}) where {T} = (x::Union{NamedTuple, Tuple, AbstractParser}) -> construct(T, x)

construct(::Type{T}, nt::NamedTuple) where {T} = ModConstruct(record(nt), T)
construct(::Type{T}, t::Tuple) where {T} = ModConstruct(sequence(t), T)

"""
    construct_exact(::Type{T}, parser)
    construct_exact(::Type{T})(parser)
    construct_exact(::Type{T}, record_fields::NamedTuple)
    construct_exact(::Type{T}, sequence_fields::Tuple)

Wrap a parser and construct values of type `T` using exact field or positional
matching instead of `StructUtils.make`.

`construct_exact` is intended for concrete struct types whose fields line up
exactly with the child parser output:

- record children must have the same field names, in the same order, as `T`
- sequence children must have the same arity and positional types as `T`

This stricter path is useful when you want predictable construction behavior and
better trimming compatibility.

The main use of this is through the `@parser` macro. But it is possible to
create it by hand for already existing types. The macro does not support
parametric types, but manual construction does.

# Examples
```jldoctest
julia> using OptParse

julia> struct Point{T}
           x::T
           y::T
       end

julia> parser = construct_exact(Point{Int}, (
           x = option("--x", integer("X")),
           y = option("--y", integer("Y")),
       ));

julia> optparse(parser, ["--x", "10", "--y", "20"])
Point{Int64}(10, 20)
```

# See Also
- [`construct`](@ref)
- [`record`](@ref)
- [`sequence`](@ref)
- [`@parser`](@ref): generates `construct_exact` parsers with `lift`-accessible types
"""
function construct_exact end

construct_exact(::Type{T}, p::AbstractParser) where {T} = ModConstructExact(p, T)
construct_exact(::Type{T}) where {T} = (x::Union{NamedTuple, Tuple, AbstractParser}) -> construct_exact(T, x)

construct_exact(::Type{T}, nt::NamedTuple) where {T} = ModConstructExact(record(nt), T)
construct_exact(::Type{T}, t::Tuple) where {T} = ModConstructExact(sequence(t), T)

# A field assignment is `field = parser_expr`, with a Symbol on the left-hand side.
@inline _parser_macro_is_field_assignment(stmt) =
    stmt isa Expr && stmt.head === :(=) && (stmt.args[1] isa Symbol)

# Recognize the @parser-internal markers. These are not real macros; they are
# only meaningful inside a `@parser struct ... end` block and are intercepted
# here as `Expr(:macrocall, ...)` nodes. Returns :description, :footer, :unknown,
# or nothing when `stmt` is not a macrocall at all.
function _parser_macro_marker_kind(stmt)
    stmt isa Expr && stmt.head === :macrocall || return nothing
    name = stmt.args[1]
    name isa Symbol || return nothing
    return if name === Symbol("@description")
        :description
    elseif name === Symbol("@footer")
        :footer
    else
        :unknown
    end
end

function _parser_macro_expand(expr)
    if !(expr isa Expr && expr.head == :struct)
        throw(ArgumentError("@parser must be applied to a struct definition."))
    end

    is_mutable = expr.args[1]
    is_mutable && throw(ArgumentError("@parser structs cannot be mutable."))

    typeexpr = expr.args[2]
    typeexpr isa Symbol || throw(ArgumentError("@parser currently only supports non-parametric type names."))

    body = expr.args[3]
    stmts = filter(x -> !(x isa LineNumberNode), body.args)

    field_defs = Any[]
    parser_fields = Any[]
    parser_bindings = Any[]
    # Ordered list of parser-level overlays applied to the whole parser, in
    # source order. Each entry is either (:description, arg), (:footer, arg),
    # or (:modifier, expr) for a bare modifier expression.
    post = Any[]

    i = 1
    n = length(stmts)
    while i <= n
        stmt = stmts[i]

        if _parser_macro_is_field_assignment(stmt)
            name = stmt.args[1]
            rhs = stmt.args[2]
            parser_name = gensym(Symbol(name, "_parser"))
            push!(parser_bindings, :(const $(parser_name) = $(rhs)))
            push!(field_defs, :($(name)::$(OptParse).valuetype($(parser_name))))
            push!(parser_fields, Expr(:kw, name, parser_name))
            i += 1
        elseif stmt isa AbstractString
            # A bare string is only valid as a field brief, which requires it to
            # be immediately followed by a field assignment. Anything else is an
            # error: parser-level prose must use @description or @footer.
            if i < n && _parser_macro_is_field_assignment(stmts[i + 1])
                next = stmts[i + 1]
                name = next.args[1]
                rhs = next.args[2]
                parser_name = gensym(Symbol(name, "_parser"))
                parser_rhs = :($(rhs) |> $(OptParse).help($(stmt)))
                push!(parser_bindings, :(const $(parser_name) = $(parser_rhs)))
                push!(field_defs, :($(name)::$(OptParse).valuetype($(parser_name))))
                push!(parser_fields, Expr(:kw, name, parser_name))
                i += 2
            else
                throw(ArgumentError(
                    "@parser: a bare string must be immediately followed by a " *
                    "field assignment to act as that field's brief. For " *
                    "parser-level help use @description or @footer."
                ))
            end
        else
            kind = _parser_macro_marker_kind(stmt)
            if kind === :description || kind === :footer
                # stmt.args = [macro_name, LineNumberNode, macro_args...]
                macro_args = stmt.args[3:end]
                if length(macro_args) != 1
                    label = kind === :description ? "@description" : "@footer"
                    throw(ArgumentError("@parser: $(label) takes exactly one argument."))
                end
                push!(post, (kind, macro_args[1]))
                i += 1
            elseif kind === :unknown
                throw(ArgumentError(
                    "@parser: unknown marker $(stmt.args[1]). Only @description " *
                    "and @footer are recognized inside @parser."
                ))
            else
                # Bare non-string expression: a parser modifier applied to the
                # whole parser as expr(parser). Lets users factor help metadata
                # into reusable modifiers (e.g. `commithelp = help(...)`).
                push!(post, (:modifier, stmt))
                i += 1
            end
        end
    end

    parser_expr = :($(OptParse).construct_exact($(typeexpr), (; $(parser_fields...))))
    for item in post
        if item[1] === :description
            parser_expr = :($(OptParse).help($(parser_expr); description = $(item[2])))
        elseif item[1] === :footer
            parser_expr = :($(OptParse).help($(parser_expr); footer = $(item[2])))
        else
            m = item[2]
            parser_expr = :($(m)($(parser_expr)))
        end
    end

    struct_expr = Expr(
        :struct,
        false,  # immutable
        Expr(:<:, typeexpr, :($(OptParse).AbstractLiftedParser)),
        Expr(:block, field_defs...),
    )

    lift_method = :($(OptParse).lift(::Type{$(typeexpr)}) = $(parser_expr))

    return quote
        $(parser_bindings...)
        $struct_expr
        $lift_method
    end
end

"""
    @parser struct TypeName
        @description "Parser description"
        @footer "Parser footer"

        "Field brief"
        field = parser_expr
        ...
    end

Define a concrete struct that doubles as a CLI parser specification.

The struct is declared as a subtype of [`AbstractLiftedParser`](@ref), and a
per-type [`lift`](@ref) method is registered so that `lift(TypeName)` returns
the parser value. The entrypoints accept the type directly, so you can write
`optparse(TypeName, args)` without keeping an explicit binding.

Each field definition in the block becomes both:

- a field in `struct TypeName`
- a field in the generated record parser

The generated struct field types are derived from the parser expressions via
[`valuetype`](@ref), so the struct shape always matches the parser output.

## Help metadata

A bare string literal immediately followed by a field assignment is lowered to
`|> help("...")` on that field parser, becoming that field's brief. A bare
string anywhere else is an error; use the markers below for parser-level help.

Two markers are recognized inside the struct body. They are not real macros and
only exist within `@parser`:

- `@description expr` — lowered to `help(parser; description = expr)`.
- `@footer expr` — lowered to `help(parser; footer = expr)`.

Each marker takes a single string-valued expression (a literal or a variable).
Markers may appear in any order and are applied to the whole parser in source
order, after all field parsers are assembled.

Any other bare expression (a variable or call that evaluates to a parser
modifier) is applied to the whole parser as `expr(parser)`. This lets you
factor help metadata into a reusable modifier, e.g. a `commithelp` value
defined as `help("Commit", description = "...", footer = "...")`.

The parser expressions on the right-hand side of field assignments are used
as-is, so this macro is mainly syntax sugar over ordinary OptParse combinators.

# Examples
```julia
julia> using OptParse

julia> @parser struct Config
           @description "Server configuration"
           @footer "Used by the development server."

           "Host"
           host = option("--host", str("HOST"))
           "Port"
           port = option("--port", integer("PORT"))
       end;

julia> optparse(Config, ["--host", "localhost", "--port", "8080"])
Config("localhost", 8080)

julia> lift(Config)  # retrieve the parser object directly
construct_exact(Config, record(...)) |> help(...)
```

# See Also
- [`lift`](@ref)
- [`AbstractLiftedParser`](@ref)
- [`construct_exact`](@ref)
- [`construct`](@ref)
- [`help`](@ref)
"""
macro parser(expr)
    return esc(_parser_macro_expand(expr))
end

# Future: parametric struct support.
# @parser struct MyType{M}
#     @description "..."
#     "this is a field brief"
#     a = option("-i", integer())
#     "this is another field brief"
#     b = option("-j", integer())
#     @footer "..."
# end
#     a = or(option("-i", integer()), option("-f", flt()))
#     b = option("-j", integer())
# ))


# primitives

## Option

"""
    option(names..., valparser::AbstractValueParser{T}) where {T}

Primitive parser that matches command-line options with associated values.

Options can be specified in several formats:
- Long form: `--option value` or `--option=value`
- Short form: `-o value`

# Arguments
- `names`: One or more option names (strings). Typically includes short (`"-o"`) and/or
  long (`"--option"`) forms. Can be provided as individual arguments or as a tuple.
- `valparser::AbstractValueParser{T}`: Value parser that determines how to parse the option's value

# Returns
A parser that matches the specified option patterns and returns a value of type `T`.

# Examples
```jldoctest
julia> using OptParse

julia> # Single long option
       port = option("--port", integer());

julia> result = optparse(port, ["--port", "8080"]);

julia> result
8080

julia> # Short and long forms
       port = option("-p", "--port", integer());

julia> result = optparse(port, ["-p", "3000"]);

julia> result
3000

julia> result = optparse(port, ["--port", "3000"]);

julia> result
3000

julia> # With equals sign
       result = optparse(port, ["--port=3000"]);

julia> result
3000

julia> # With constraints
       level = option("-l", "--level", choice(["debug", "info", "warn"]));

julia> result = optparse(level, ["-l", "DEBUG"]);

julia> result
"debug"

julia> @enum Mode begin
           Debug
           Release
       end

julia> mode = option("--mode", choice(Mode));

julia> optparse(mode, ["--mode", "release"])
Release::Mode = 1
```

# Notes
- The first matching pattern is used
- `=` attachment is supported for long options only
- Option names should include their prefix (`-` or `--`)
"""
function option end

option(names::Tuple{Vararg{String}}, valparser::AbstractValueParser) =
    ArgOption(names, valparser)
option(opt1::String, valparser::AbstractValueParser) =
    ArgOption((opt1,), valparser)
option(opt1::String, opt2::String, valparser::AbstractValueParser) =
    ArgOption((opt1, opt2), valparser)
option(opt1::String, opt2::String, opt3::String, valparser::AbstractValueParser) =
    ArgOption((opt1, opt2, opt3), valparser)

option(names::Tuple{Vararg{String}}) = (valp::AbstractValueParser) -> option(names, valp)

## Switch

"""
    switch(names...)

Primitive parser that requires a boolean flag to be present.

Switches represent required flag markers used to activate features or guard specific
subtrees. When present in arguments, they indicate `true`; when absent, parsing fails
(unless wrapped with modifiers like `optional` or `default`).

# Arguments
- `names...`: One or more flag names (strings). Can include short (`"-v"`) and/or
  long (`"--verbose"`) forms

# Returns
A parser that returns `true` when the flag is present.

# Examples
```jldoctest
julia> using OptParse

julia> # Simple switch
       experimental = switch("--experimental");

julia> result = optparse(experimental, ["--experimental"]);

julia> result
true

julia> # Repeated names
       debug = switch("-d", "--debug");

julia> result = optparse(debug, ["-d"]);

julia> result
true

julia> result = optparse(debug, ["--debug"]);

julia> result
true

```

# Notes
- By itself, `switch` requires the flag to be present (fails if absent)
- Use `flag` for optional boolean flags that default to `false`
- Supports bundled short options (e.g., `-abc` equivalent to `-a -b -c`)

# See Also
- [`flag`](@ref): Optional flag that defaults to `false`
"""
function switch end

switch(names...) = ArgGate(names)

## Flag

"""
    flag(names...)

Convenience function for an optional flag that defaults to `false`.

This is equivalent to `default(switch(names...), false)`. When the flag is
present in arguments, it returns `true`; when absent, it returns `false`.

# Arguments
- `names...`: One or more flag names (strings)

# Returns
A parser that returns `true` if the flag is present, `false` otherwise.

# Examples
```jldoctest
julia> using OptParse

julia> # Basic usage
       verbose = flag("-v", "--verbose");

julia> result = optparse(verbose, String[]);

julia> result
false

julia> result = optparse(verbose, ["-v"]);

julia> result
true

julia> # In an record parser
       parser = record(;
           help = flag("-h", "--help"),
           version = flag("--version"),
           quiet = flag("-q", "--quiet")
       );

julia> result = optparse(parser, ["-h", "--version"]);

julia> (result.help, result.version, result.quiet)
(true, true, false)

julia> verbosity = many(switch("-v")); # Repeated verbosity levels

julia> result = optparse(verbosity, ["-v", "-v", "-v"]);

julia> result
3-element Vector{Bool}:
 1
 1
 1
```

# Implementation Note
This is implemented as: `default(switch(names...), false)`

# See Also
- [`switch`](@ref): Required flag that fails if absent
- [`default`](@ref): General modifier for default values
"""
function flag end

flag(names...) = default(ArgGate(names), false)

## Toggle

"""
    toggle(name)

Tri-valued flag pair `--[no-]x` returning `true`, `false`, or `nothing`.

`toggle` derives the negative spelling from the positive long name:
`toggle("--tags")` matches `--tags` and `--no-tags`. It returns `true` for
the positive spelling, `false` for the negative one, and `nothing` when
neither spelling is present. Using the same spelling twice is an error,
and so is using both spellings.

# Arguments
- `name`: The positive long flag name (e.g. `"--tags"`). The negative
  spelling `"--no-tags"` is derived automatically.

# Returns
A parser that returns `Union{Bool, Nothing}`.

# Examples
```julia
tags = toggle("--tags")

optparse(tags, String[])        # nothing
optparse(tags, ["--tags"])      # true
optparse(tags, ["--no-tags"])   # false
```

# See Also
- [`flag`](@ref): Optional flag that defaults to `false`
- [`switch`](@ref): Required flag that fails if absent
"""
function toggle end

toggle(name) = default(ArgToggle(name), nothing)

## Constant

"""
    @constant(val)

Macro that creates a parser which always returns the specified constant value.

This is useful for tagging different branches in an `or` combinator or for providing
fixed values in your parsed result structure.

# Arguments
- `val`: The constant value to return (can be any type)

# Returns
A parser that always succeeds and returns `val` without consuming any input.

# Examples
```jldoctest
julia> using OptParse

julia> # Tagging subcommands
       addCmd = command("add", record(;
           action = @constant(:add),
           key = arg(str("KEY")),
           value = arg(str("VALUE"))
       ));

julia> removeCmd = command("remove", record(;
           action = @constant(:remove),
           key = arg(str("KEY"))
       ));

julia> parser = or(addCmd, removeCmd);

julia> result = optparse(parser, ["add", "username", "alice"]);

julia> result.action
Val{:add}()

julia> result.key
"username"

julia> result.value
"alice"

julia> # Providing metadata
       parser2 = record(;
           version = @constant(Symbol("1.0.0")),
           name = arg(str())
       );

julia> result = optparse(parser2, ["myapp"]);

julia> result.version
Val{Symbol("1.0.0")}()

julia> result.name
"myapp"
```

# Notes
- Does not consume any command-line tokens
- Always succeeds (never fails to parse)
- Useful for discriminating between branches in an `or` combinator
"""
macro constant(val)
    return :(ArgConstant($val))
end

## Arg

"""
    arg(valparser::AbstractValueParser{T}) where {T}

Primitive parser for positional arguments not associated with a flag or option.

Arguments are parsed based on their position in the command line and must appear
in the order they're defined (though they can be interspersed with options).

# Arguments
- `valparser::AbstractValueParser{T}`: Value parser that determines how to parse the argument's value

# Returns
A parser that matches a positional argument and returns a value of type `T`.

# Examples
```jldoctest
julia> using OptParse

julia> # Single argument
       source = arg(str("SOURCE"));

julia> result = optparse(source, ["/path/to/file"]);

julia> result
"/path/to/file"

julia> # Repeated positional arguments
       parser = record(;
           source = arg(str("SOURCE")),
           dest = arg(str("DEST"))
       );

julia> result = optparse(parser, ["/from/here", "/to/here"]);

julia> result.source
"/from/here"

julia> result.dest
"/to/here"

julia> # Variable number of arguments
       files = many(arg(str("FILE")));

julia> result = optparse(files, ["file1.txt", "file2.txt", "file3.txt"]);

julia> result
3-element Vector{String}:
 "file1.txt"
 "file2.txt"
 "file3.txt"

julia> # Arguments with type constraints
       port = arg(integer(min=1000, max=65535));

julia> result = optparse(port, ["8080"]);

julia> result
8080

julia> # Mixed with options (order flexible)
       parser = record(;
           input = arg(str("INPUT")),
           output = option("-o", "--output", str()),
           verbose = flag("-v")
       );

julia> result = optparse(parser, ["input.txt", "-o", "output.txt", "-v"]);

julia> result.input
"input.txt"

julia> result = optparse(parser, ["-v", "input.txt", "-o", "output.txt"]);

julia> result.input
"input.txt"
```

# Notes
- Arguments must be present unless wrapped with `optional` or `default`
- The `metavar` in the value parser is used in diagnostics and usage output
- Arguments are parsed in order but can be interspersed with options
- After `--`, remaining tokens are treated as positional input
"""
function arg end

arg(valparser::AbstractValueParser) = ArgArgument(valparser)
arg() = (valp::AbstractValueParser) -> arg(valp)

## command

"""
    command(name::String, p::AbstractParser)
    command(name::String, alias::String, p::AbstractParser)
    command(names::Tuple{Vararg{String}}, p::AbstractParser)

Primitive parser that matches a subcommand and its associated arguments.

Commands are a hybrid between an option and a constructor - they match a specific
keyword and then delegate to another parser for the remaining arguments. This is
the primary way to implement subcommands in CLI applications.

# Arguments
- `name::String`: The command name to match
- `p::AbstractParser`: The parser to use for arguments following the command

All three forms also accept an [`AbstractLiftedParser`](@ref) subtype in place of `p`.
For example, `command("show", ShowOptions)` uses [`lift(ShowOptions)`](@ref lift).

# Returns
A parser that matches the command name and then parses the remaining arguments
using the provided parser.

# Examples
```jldoctest
julia> using OptParse

julia> # Simple command
       instantiate = command("instantiate", record(;
           verbose = flag("-v", "--verbose"),
           manifest = flag("-m", "--manifest")
       ));

julia> result = optparse(instantiate, ["instantiate", "-v", "-m"]);

julia> (result.verbose, result.manifest)
(true, true)

julia> # Repeated commands with or combinator
       addCmd = command("add", record(;
           action = @constant(:add),
           packages = many(arg(str("PACKAGE")))
       ));

julia> removeCmd = command("remove", record(;
           action = @constant(:remove),
           packages = many(arg(str("PACKAGE")))
       ));

julia> pkgParser = or(addCmd, removeCmd);

julia> result = optparse(pkgParser, ["add", "OptParse", "DataFrames"]);

julia> result.action
Val{:add}()

julia> result.packages
2-element Vector{String}:
 "OptParse"
 "DataFrames"

julia> result = optparse(pkgParser, ["remove", "OldPkg"]);

julia> result.action
Val{:remove}()

julia> result.packages
1-element Vector{String}:
 "OldPkg"
```

# Notes
- Command name must match exactly (case-sensitive)
- Commands consume their name token from the input
- Often combined with `or` to provide multiple subcommands
- Can be nested to create hierarchical command structures
"""
function command end

command(names::Tuple{Vararg{String}}, p::AbstractParser) = ArgCommand(names, p)
command(name::String, p::AbstractParser) = ArgCommand((name,), p)
command(name::String, alias::String, p::AbstractParser) = ArgCommand((name, alias), p)

command(names::Tuple{Vararg{String}}, T::Type{<:AbstractLiftedParser}) = command(names, lift(T))
command(name::String, T::Type{<:AbstractLiftedParser}) = command((name,), T)
command(name::String, alias::String, T::Type{<:AbstractLiftedParser}) = command((name, alias), T)

## helpcommand

"""
    helpcommand()
    helpcommand(name::String)
    helpcommand(name::String, alias::String)
    helpcommand(names::Tuple{Vararg{String}})

Convenience parser for an explicit top-level help command.

`helpcommand()` behaves like a subcommand parser rooted at `"help"`. It
collects any following positional tokens as a help scope and completes to
[`HelpRequest`](@ref), which can later be handled by a higher-level runner.

This parser does not render help by itself. It only parses and returns the
requested help scope.

This parser is available as a normal public building block and can be used
inside ordinary parser trees. Higher-level entrypoints such as [`runparse`](@ref)
may also inject it automatically at the top level.

# Examples
```jldoctest
julia> using OptParse

julia> req = optparse(helpcommand(), ["help", "remote", "add"]);

julia> req isa HelpRequest
true

julia> req.argv
2-element Vector{String}:
 "remote"
 "add"
```

# See Also
- [`command`](@ref)
- [`generate_help`](@ref)
- [`runparse`](@ref)
"""
function helpcommand end

helpcommand() = helpcommand("help")
helpcommand(names::Tuple{Vararg{String}}) =
    command(
    names,
    construct(HelpRequest, (; argv = many(arg(str("COMMAND")))))
) |> help("Show help for a command or subcommand")
helpcommand(name::String) = helpcommand((name,))
helpcommand(name::String, alias::String) = helpcommand((name, alias))


# constructors

## Record

"""
    record(; parsers...)
    record(obj::NamedTuple)
    record(objlabel, obj::NamedTuple)

Constructor that creates a parser from keyword arguments (or a named tuple) of
parsers, returning a named tuple of parsed values.

This is the primary way to combine several parsers into a cohesive structure. Each value
should be a parser, and the result will be a named tuple with the same
field names containing the parsed values.

# Arguments
- `parsers...`: Keyword arguments where each value is a parser
- `obj::NamedTuple`: Named tuple where each field is a parser
- `objlabel`: Optional label used in diagnostics and stored as record metadata

# Returns
A parser that returns a named tuple with the same field names as the input parsers,
where each field
contains the parsed result from the corresponding parser.

# Examples
```jldoctest
julia> using OptParse

julia> # Basic usage
       parser = record(;
           name = option("-n", "--name", str()),
           port = option("-p", "--port", integer()),
           verbose = flag("-v")
       );

julia> result = optparse(parser, ["-n", "server", "-p", "8080", "-v"]);

julia> result.name
"server"

julia> result.port
8080

julia> result.verbose
true

julia> parser = record("config", (
           host = option("--host", str()),
           port = option("--port", integer())
       )); # With a label for clearer diagnostics

julia> result = optparse(parser, ["--host", "localhost", "--port", "3000"]);

julia> result.host
"localhost"

julia> parser = record(;
           server = record(;
               host = option("--host", str()),
               port = option("--port", integer())
           ),
           timeout = option("--timeout", integer())
       );  # Nested records

julia> result = optparse(parser, ["--host", "localhost", "--port", "8080", "--timeout", "30"]);

julia> result.server.host
"localhost"

julia> result.server.port
8080

julia> result.timeout
30
```

# Notes
- Parsers can appear in any order in the command line (unless they're positional arguments)
- All parsers must succeed unless they're optional or have defaults
- Type-stable: the return type is fully determined at compile time
- Field names become the keys in the result

# See Also
- [`combine`](@ref): Combine multiple records into one
- [`sequence`](@ref): Ordered tuple constructor
"""
function record end

record(obj::NamedTuple) = ConstrObject(obj)
record(objlabel, obj::NamedTuple) = ConstrObject(obj; label = objlabel)

record(;parsers...) = ConstrObject(values(parsers))

## Combine

"""
    combine(objs...)
    combine(label::String, objs...)

Constructor that combines several record parsers into a single parser.

This is useful for composing parsers from reusable components or for organizing
large parser definitions into logical groups.

# Arguments
- `label::String = ""`: Optional label used in diagnostics and stored as object metadata
- `objs...`: Repeated record parsers to merge


# Returns
A parser that combines all fields from the input records into a single result.

# Examples
```jldoctest
julia> using OptParse

julia> # Reusable parser components
       commonOpts = record(;
           verbose = flag("-v", "--verbose"),
           quiet = flag("-q", "--quiet")
       );

julia> networkOpts = record(;
           host = option("--host", str()),
           port = option("--port", integer())
       );

julia> # Merge into single parser
       parser = combine(commonOpts, networkOpts);

julia> result = optparse(parser, ["-v", "--host", "localhost", "--port", "8080"]);

julia> result.verbose
true

julia> result.host
"localhost"

julia> result.port
8080

julia> # With label
       parser = combine("server_options", commonOpts, networkOpts);

julia> result = optparse(parser, ["--host", "127.0.0.1", "--port", "3000", "-v"]);

julia> result.host
"127.0.0.1"
```

# Notes
- Field names must be unique across all merged records
- Duplicate field names will cause an error
- Maintains type stability
- Useful for DRY (Don't Repeat Yourself) principle in parser definitions

# See Also
- [`record`](@ref): Create parser from single named tuple
- [`concat`](@ref): Similar operation for sequence constructors
"""
function combine end


combine(objs...) = ConstrObject(_merge(objs))
combine(label::String, objs...) = ConstrObject(_merge(objs); label)

## Or

"""
    or(parsers...)

Combinator that creates a parser matching exactly one of the provided parsers.

The `or` combinator tries each parser in sequence and succeeds with the first one
that matches. All parsers are mutually exclusive - only one can succeed. This is
the primary way to implement subcommands or alternative parsing branches.

`or(...)` is order-dependent: branches are tried in the order they are listed,
and the first semantic match wins. Put broader positional parsers like
`arg(...)` or `many(arg(...))` last.

# Arguments
- `parsers...`: Variable number of parsers to try in order

# Returns
A parser that returns the result of the first successfully matching parser.

# Examples
```jldoctest
julia> using OptParse

julia> # Subcommands
       addCmd = command("add", record(;
           action = @constant(:add),
           packages = many(arg(str("PACKAGE")))
       ));

julia> removeCmd = command("remove", record(;
           action = @constant(:remove),
           packages = many(arg(str("PACKAGE")))
       ));

julia> parser = or(addCmd, removeCmd);

julia> result = optparse(parser, ["add", "Package1", "Package2"]);

julia> result.action
Val{:add}()

julia> result.packages
2-element Vector{String}:
 "Package1"
 "Package2"

julia> result = optparse(parser, ["remove", "OldPackage"]);

julia> result.action
Val{:remove}()

julia> # Alternative formats
       helpFormat = or(
           switch("-h"),
           switch("--help"),
           switch("-?")
       );

julia> result = optparse(helpFormat, ["-h"]);

julia> result
true

julia> result = optparse(helpFormat, ["--help"]);

julia> result
true

julia> # Different configuration modes
       config = or(
           record(; mode = @constant(:file), file = option("-f", str())),
           record(; mode = @constant(:inline), config = option("-c", str()))
       );

julia> result = optparse(config, ["-f", "config.toml"]);

julia> result.mode
Val{:file}()

julia> result.file
"config.toml"
```

# Notes
- Parsers are tried in order; first semantic match wins
- If no parser matches, the overall parse fails
- Use with `@constant` to tag which branch was taken
- Type of result is `Union` of all parser return types (type-stable)
- All alternatives should typically be mutually exclusive for clarity

# See Also
- [`command`](@ref): Often used with `or` for subcommands
- `@constant`: Useful for tagging branches
"""
function or end

or(parsers...) = ConstrOr(parsers)


## Sequence

"""
    sequence(parsers...; kw...)
    sequence(label::String, parsers...; kw...)

Constructor that creates an ordered sequence parser from several parsers.

Similar to `record` but maintains argument order and returns a tuple instead of
a named tuple. The order of results matches the order of parsers, even if command-line
arguments appear in a different order.

# Arguments
- `label::String`: Optional label used in diagnostics and stored as tuple metadata
- `parsers...`: Variable number of parsers in desired result order

# Returns
A parser that returns a tuple of parsed values in the same order as the parsers.

# Examples
```jldoctest
julia> using OptParse

julia> # Basic tuple
       parser = sequence(
           option("-x", integer()),
           option("-y", integer())
       );

julia> result = optparse(parser, ["-y", "20", "-x", "10"]);

julia> result
(10, 20)

julia> # With label
       parser = sequence("coordinates",
           option("-x", integer()),
           option("-y", integer()),
           option("-z", integer())
       );

julia> result = optparse(parser, ["-z", "30", "-x", "10", "-y", "20"]);

julia> result
(10, 20, 30)

julia> # Mixed with arguments
       parser = sequence(
           arg(str("INPUT")),
           option("-o", str()),
           switch("-v")
       );

julia> result = optparse(parser, ["input.txt", "-v", "-o", "output.txt"]);

julia> result
("input.txt", "output.txt", true)

```

# Notes
- Return order is determined by parser definition order, not argument order
- More restrictive than `record` - cannot access results by name
- Useful when you need guaranteed ordering
- Can be nested for complex structures

# See Also
- [`record`](@ref): Named tuple constructor (more flexible)
- [`concat`](@ref): Concatenate multiple sequences
"""
function sequence end

sequence(parsers...; kw...) = ConstrTuple(parsers; kw...)
sequence(parsers::Tuple{Vararg{AbstractParser}}; kw...) = ConstrTuple(parsers; kw...)
sequence(label::String, parsers...; kw...) = ConstrTuple(parsers; label, kw...)
sequence(label::String, parsers::Tuple{Vararg{AbstractParser}}; kw...) = ConstrTuple(parsers; label, kw...)

## Concat

"""
    concat(seqs...; label = "")

Constructor that concatenates several sequence parsers into a single flat tuple.

This is useful for composing parsers from reusable sequence components while maintaining
a single flat result structure.

# Arguments
- `seqs...`: Repeated sequence parsers to concatenate

# Keywords
- `label::String = ""`: Optional label used in diagnostics and stored as tuple metadata

# Returns
A parser that combines all elements from the input tuples into a single flat tuple.

# Examples
```jldoctest
julia> using OptParse

julia> # Reusable sequence components
       positionArgs = sequence(
           option("-x", integer()),
           option("-y", integer())
       );

julia> sizeArgs = sequence(
           option("--width", integer()),
           option("--height", integer())
       );

julia> # Concatenate into single tuple
       parser = concat(positionArgs, sizeArgs);

julia> result = optparse(parser, ["-x", "10", "-y", "20", "--width", "100", "--height", "50"]);

julia> result
(10, 20, 100, 50)

julia> # With label
       parser = concat(
           sequence(option("--host", str())),
           sequence(option("--port", integer())),
           label = "connection"
       );

julia> result = optparse(parser, ["--host", "localhost", "--port", "8080"]);

julia> result
("localhost", 8080)

julia> # Repeated concatenations
       headerArgs = sequence(option("-H", str()));

julia> bodyArgs = sequence(option("-d", str()));

julia> authArgs = sequence(option("-u", str()), option("-p", str()));

julia> httpParser = concat(headerArgs, bodyArgs, authArgs, label = "http_request");

julia> result = optparse(httpParser, ["-H", "Content-Type: json", "-d", "data", "-u", "user", "-p", "pass"]);

julia> result
("Content-Type: json", "data", "user", "pass")
```

# Notes
- Results in a flat tuple, not nested tuples
- Maintains order across all concatenated sequences
- Useful for DRY principle with sequence-based parsers

# See Also
- [`sequence`](@ref): Create individual sequences
- [`combine`](@ref): Similar operation for record constructors
"""
function concat end

concat(seqs...; label = "") = ConstrTuple(_concat(seqs); label)
