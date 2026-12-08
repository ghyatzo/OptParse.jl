@sum_type OptionState{X, E} :hidden begin
    NotMatched
    Matched{X}(value::X)
    Invalid{E}(error::E)
end

@enum OptionErrCode::UInt8 begin
    OPTION_NoMoreOptions
    OPTION_EndOfInput
    OPTION_Duplicate
    OPTION_MissingValue
    OPTION_AmbiguousValue
    OPTION_NoMatch
    OPTION_Missing
end

struct ArgOptionError <: AbstractParseError
    code::OptionErrCode
    token::String
    detail::String
end

function render_error(io::IO, err::ArgOptionError)
    return if err.code == OPTION_NoMoreOptions
        print(io, "No more options can be parsed")
    elseif err.code == OPTION_EndOfInput
        print(io, "Expected an option, got end of input")
    elseif err.code == OPTION_Duplicate
        print(io, "Option $(err.token) cannot be used multiple times")
    elseif err.code == OPTION_MissingValue
        print(io, "Option $(err.token) requires a value")
    elseif err.code == OPTION_AmbiguousValue
        print(io, "Option value $(err.detail) for '$(err.token)' is ambiguous. Use the $(err.token)=$(err.detail) format.")
    elseif err.code == OPTION_NoMatch
        print(io, "Unexpected option: $(err.token)")
    elseif err.code == OPTION_Missing
        print(io, "Missing required option(s): $(err.detail)")
    else
        print(io, "unreachable")
    end
end

# options with values: -o 123 / --option valu
struct ArgOption{T, E, S, P, R} <: AbstractParser{T, E, S, P, R}
    initialState::S
    valparser::P
    #
    names::Vector{String}


    ArgOption(names::Tuple{Vararg{String}}, valparser::AbstractValueParser{T, IE}) where {T, IE} = begin
        for name in names
            if !startswith(name, r"^--?[^-]")
                throw(ArgumentError("Flags and option names must start with `-` or `--`."))
            end
            if startswith(name, r"^-[^-]") && length(name) > 2
                throw(ArgumentError("Short options and flags must only have 1 character."))
            end
        end

        UE = Union{ArgOptionError, IE}
        new{T, UE, OptionState{T, IE}, typeof(valparser), 10}(
            OptionState{T, IE}'.NotMatched,
            valparser,
            [names...]
        )
    end
end

usage(p::ArgOption) = UsageOption(p.names, metavar(p.valparser); annotations = usage_annotations(p.valparser))

helpentries(p::ArgOption, rt::OverlayContext) = [HelpEntry(usage(p), helpinfo(rt))]

focused_helpdoc(
    p::ArgOption{<:Any, <:Any, <:OptionState},
    ::Context{<:OptionState},
    prefix::Vector{String},
    rt::OverlayContext
) = HelpDoc(prefix, usage(p), helpinfo(rt), HelpEntry[])


function parse(p::ArgOption{T, E, S}, ctx::Context{S}) where {T, E, IE <: E, S <: OptionState{T, IE}}

    if options_terminated(ctx)
        return InnerResult{S, E}(innerErr(ArgOptionError(OPTION_NoMoreOptions, "", "")))
    elseif hasnone(ctx)
        return InnerResult{S, E}(innerErr(ArgOptionError(OPTION_EndOfInput, "", "")))
    end

    tok = peek(ctx)

    # When the input contains `--` is a signal to stop parsing options
    if (tok === "--")
        nextctx = with_options_terminated(ctx, true)
        return InnerResult{S, E}(innerOk(nextctx, 1; counts_as_match = false))
    end

    matched = @cases state(ctx) begin
        NotMatched => false
        Matched(_) => true
        Invalid(_) => false
    end
    (; Matched, Invalid) = S'

    # when options are of the form `--option value`
    if tok in p.names

        if matched
            return InnerResult{S, E}(innerErr(ArgOptionError(OPTION_Duplicate, tok, ""); consumed = 1))
        end

        if haslessthan(2, ctx) || peek(ctx, 2) == "--"
            return InnerResult{S, E}(innerErr(ArgOptionError(OPTION_MissingValue, tok, ""); consumed = 1))
        end

        val = peek(ctx, 2)
        if occursin(r"^--?[a-zA-Z].*", val)
            return InnerResult{S, E}(innerErr(ArgOptionError(OPTION_AmbiguousValue, tok, val); consumed = 1))
        end

        result = p.valparser(val)

        nextstate = is_error(result) ? Invalid(unwrap_error(result)) : Matched(unwrap(result))
        nextctx = with_state(ctx, nextstate)
        return InnerResult{S, E}(innerOk(nextctx, 2))
    end

    # when options are of the form `--option=value`
    prefixes = filter(p.names) do name
        startswith(name, "--")
    end
    map!(prefixes) do name
        "$name="
    end
    for prefix in prefixes
        startswith(tok, prefix) || continue

        if matched
            return InnerResult{S, E}(innerErr(ArgOptionError(OPTION_Duplicate, prefix[1:(end - 1)], ""); consumed = 1))
        end

        value = tok[(length(prefix) + 1):end]
        result = p.valparser(value)

        nextstate = is_error(result) ? Invalid(unwrap_error(result)) : Matched(unwrap(result))
        nextctx = with_state(ctx, nextstate)
        return InnerResult{S, E}(innerOk(nextctx, 1))

    end

    return InnerResult{S, E}(innerErr(ArgOptionError(OPTION_NoMatch, tok, "")))
end

resolution_t(::Type{P}) where {P <: ArgOption} = Resolved{state_t(P), ArgOptionError}

function resolve(p::ArgOption, st)
    return @cases st begin
        NotMatched => Resolved'.Err(ArgOptionError(OPTION_Missing, "", _names_detail(p.names)))
        Matched(_) => Resolved'.Ok(st)
        Invalid(_) => Resolved'.Ok(st)
    end
end

function complete(p::ArgOption{T, E, S}, st::S) where {T, E, IE <: E, S <: OptionState{T, IE}}
    @cases st begin
        NotMatched => return Result{T, E}'.Err(ArgOptionError(OPTION_Missing, "", _names_detail(p.names)))
        Matched(value) => return Result{T, E}'.Ok(value)
        Invalid(error) => return Result{T, E}'.Err(error)
    end
end
