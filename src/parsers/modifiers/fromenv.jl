@sum_type FromEnvState{X} :hidden begin
    NotMatched
    Matched{X}(state::X)
end

struct ModFromEnvError <: AbstractParseError
    envvar::String
    # Nothing means the variable is unset; otherwise this is the expected metavar.
    expected::Union{Nothing, String}
end

function render_error(io::IO, err::ModFromEnvError)
    if isnothing(err.expected)
        print(io, "Environment variable ", err.envvar, " is not set")
    else
        print(io, "Invalid value for environment variable ", err.envvar, ": expected ", err.expected)
    end
    return nothing
end

struct ModFromEnv{T, E, S, P, R} <: AbstractParser{T, E, S, P, R}
    initialState::S
    parser::P
    envvar::String

    function ModFromEnv(parser::P, envvar::AbstractString) where {P <: Union{ArgOption, ArgArgument}}
        S = FromEnvState{state_t(P)}
        E = Union{err_t(P), ModFromEnvError}
        return new{val_t(P), E, S, P, priority(P)}(S'.NotMatched, parser, envvar)
    end
end

@autospecialize p function usage(p::ModFromEnv)
    node = UsageOptional(usage(p.parser))
    return @set node.annotations = ["[env: " * p.envvar * "]"]
end

@autospecialize p helpentries(p::ModFromEnv, rt::OverlayContext) =
    HelpEntry[HelpEntry(usage(p), helpinfo(rt))]

@autospecialize p ctx function focused_helpdoc(
        p::ModFromEnv, ctx::Context, prefix::Vector{String}, rt::OverlayContext
    )
    return HelpDoc(prefix, usage(p), helpinfo(rt), helpentries(p, rt))
end

@autospecialize p ctx function parse(
        p::ModFromEnv{<:Any, E, FromEnvState{S}, P},
        ctx::Context{FromEnvState{S}}
    ) where {E, S, P <: AbstractParser{<:Any, <:Any, S}}
    WES = FromEnvState{S}
    childstate = @cases state(ctx) begin
        NotMatched => p.parser.initialState
        Matched(st) => st
    end

    # A final option terminator supplies no positional value.
    if p.parser isa ArgArgument && !options_terminated(ctx) &&
            remaining_len(ctx) == 1 && peek(ctx) == "--"
        nextctx = with_options_terminated(ctx, true)
        return InnerResult{WES, E}(innerOk(nextctx, 1; counts_as_match = false))
    end

    result = parse(p.parser, with_state(ctx, childstate))
    if is_error(result)
        if res_num_consumed(result) == 0
            return InnerResult{WES, E}(innerOk(ctx, consumed_empty(ctx); counts_as_match = false))
        end
        return InnerResult{WES, E}(innerErr{E}(result))
    end

    parsed = unwrap(result)
    counts_as_match = res_matchcounts(parsed)
    nextstate = counts_as_match ? WES'.Matched(res_nextstate(parsed)) : state(ctx)
    nextctx = restate(res_nextctx(parsed), nextstate)
    return InnerResult{WES, E}(innerOk(nextctx, res_consumed(parsed); counts_as_match))
end

struct EnvironmentInput
    value::String
end

resolution_t(::Type{<:ModFromEnv{T, E, S, P}}) where {T, E, S, P} =
    Resolved{Union{state_t(P), EnvironmentInput}, ModFromEnvError}

function resolve(p::ModFromEnv, st::FromEnvState)
    childstate = @cases st begin
        Matched(s) => s
        NotMatched => p.parser.initialState
    end
    R = resolution_t(typeof(p))
    child = resolve(p.parser, childstate)
    !is_error(child) && return R'.Ok(unwrap(child))

    value = get(ENV, p.envvar, nothing)
    return isnothing(value) ? R'.Err(ModFromEnvError(p.envvar, nothing)) : R'.Ok(EnvironmentInput(value))
end


complete(p::ModFromEnv{T, E}, st) where {T, E} =
    Result{T, E}(complete(p.parser, st))

function complete(p::ModFromEnv{T, E}, input::EnvironmentInput) where {T, E}
    result = p.parser.valparser(input.value)
    if is_error(result)
        # Environment values can contain secrets.
        return Result{T, E}'.Err(ModFromEnvError(p.envvar, metavar(p.parser.valparser)))
    end
    return Result{T, E}'.Ok(unwrap(result))
end
