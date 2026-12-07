@enum ConstructErrCode::UInt8 begin
    CONSTRUCT_MakeFailed
end

@generated function construct_type_name(::Type{T}) where {T}
    return :($(string(T)))
end

struct ModConstructError <: AbstractParseError
    code::ConstructErrCode
    typename::String
    detail::String
end

function render_error(io::IO, err::ModConstructError)
    return if err.code == CONSTRUCT_MakeFailed
        print(io, "Could not construct type ", err.typename)
        !isempty(err.detail) && print(io, ". ", err.detail)
    else
        print(io, "unreachable")
    end
end


struct ModConstruct{T, E, S, P, R} <: AbstractParser{T, E, S, P, R}
    initialState::S
    parser::P

    function ModConstruct(p::AbstractParser{K}, ::Type{T}) where {
            T, K <: Union{NamedTuple, Tuple},
        }

        if !Base.isstructtype(T)
            throw(ArgumentError("Type $T must be a struct type."))
        end

        @static if juliac
            if !Base.isconcretetype(T)
                throw(ArgumentError("Type $T is not a concrete type."))
            end
        end

        return new{T, joinerr(ModConstructError, err_t(p)), state_t(typeof(p)), typeof(p), priority(typeof(p))}(p.initialState, p)
    end
end

struct ModConstructExact{T, E, S, P, R} <: AbstractParser{T, E, S, P, R}
    initialState::S
    parser::P

    function ModConstructExact(p::AbstractParser{K}, ::Type{T}) where {
            T, K <: Union{NamedTuple, Tuple},
        }

        if !Base.isstructtype(T)
            throw(ArgumentError("Type $T must be a struct type."))
        end

        if !Base.isconcretetype(T)
            throw(ArgumentError("Type $T is not a concrete type."))
        end

        if K <: NamedTuple
            _validate_exact_record(T, K)
        else
            _validate_exact_sequence(T, K)
        end

        return new{T, joinerr(ModConstructError, err_t(p)), state_t(typeof(p)), typeof(p), priority(typeof(p))}(p.initialState, p)
    end
end

function _validate_exact_record(::Type{T}, ::Type{K}) where {T, K <: NamedTuple}
    expected = fieldnames(T)
    actual = fieldnames(K)

    if expected != actual
        throw(
            ArgumentError(
                "construct_exact requires record fields to match $(expected), got $(actual)."
            )
        )
    end

    for i in eachindex(expected)
        actual_t = fieldtype(K, i)
        target_t = fieldtype(T, i)
        if !(actual_t <: target_t)
            throw(
                ArgumentError(
                    "construct_exact field $(expected[i]) expects $(target_t), got $(actual_t)."
                )
            )
        end
    end

    return nothing
end

function _validate_exact_sequence(::Type{T}, ::Type{K}) where {T, K <: Tuple}
    if fieldcount(T) != fieldcount(K)
        throw(
            ArgumentError(
                "construct_exact requires $(fieldcount(T)) positional values, got $(fieldcount(K))."
            )
        )
    end

    for i in 1:fieldcount(T)
        actual_t = fieldtype(K, i)
        target_t = fieldtype(T, i)
        if !(actual_t <: target_t)
            throw(
                ArgumentError(
                    "construct_exact positional field $i expects $(target_t), got $(actual_t)."
                )
            )
        end
    end

    return nothing
end

@generated function _make_exact(::Type{T}, val::NamedTuple{names}) where {T, names}
    args = [:(getproperty(val, $(QuoteNode(name)))) for name in fieldnames(T)]
    return :(T($(args...)))
end

@generated function _make_exact(::Type{T}, val::Vals) where {T, Vals <: Tuple}
    args = [:(val[$i]) for i in 1:fieldcount(Vals)]
    return :(T($(args...)))
end

@inline @autospecialize p usage(p::ModConstruct) = usage(p.parser)
@inline @autospecialize p usage(p::ModConstructExact) = usage(p.parser)

@inline @autospecialize p helpentries(p::ModConstruct, rt::OverlayContext) = helpentries(p.parser, rt)
@inline @autospecialize p helpentries(p::ModConstructExact, rt::OverlayContext) = helpentries(p.parser, rt)

@inline @autospecialize p ctx focused_helpdoc(
    p::ModConstruct{<:Any, <:Any, S, P},
    ctx::Context{S},
    prefix::Vector{String},
    rt::OverlayContext
) where {S, P <: AbstractParser{<:Any, <:Any, S}} =
    focused_helpdoc(p.parser, ctx, prefix, rt)

@inline @autospecialize p ctx focused_helpdoc(
    p::ModConstructExact{<:Any, <:Any, S, P},
    ctx::Context{S},
    prefix::Vector{String},
    rt::OverlayContext
) where {S, P <: AbstractParser{<:Any, <:Any, S}} =
    focused_helpdoc(p.parser, ctx, prefix, rt)

@inline @autospecialize p ctx parse(p::ModConstruct{T, E, S, P}, ctx::Context{S}) where {T, E, S, P <: AbstractParser{<:Any, <:E, S}} =
    InnerResult{S, E}(parse(p.parser, ctx))

@inline @autospecialize p ctx parse(p::ModConstructExact{T, E, S, P}, ctx::Context{S}) where {T, E, S, P <: AbstractParser{<:Any, <:Any, S}} =
    InnerResult{S, E}(parse(p.parser, ctx))

resolution_t(::Type{<:ModConstruct{T, E, S, P}}) where {T, E, S, P} = resolution_t(P)

resolve(p::ModConstruct, st) = resolve(p.parser, st)

@autospecialize p function complete(
        p::ModConstruct{T, E}, st
    ) where {T, E}
    child_res = complete(p.parser, st)
    if is_error(child_res)
        return Result{T, E}'.Err(unwrap_error(child_res))
    else
        val = unwrap(child_res)
        try
            return Result{T, E}'.Ok(StructUtils.make(T, val))
        catch err
            err isa InterruptException && rethrow()
            return Result{T, E}'.Err(
                ModConstructError(
                    CONSTRUCT_MakeFailed,
                    construct_type_name(T),
                    "Check that field names and types match and that the target constructor accepts the provided values."
                )
            )
        end
    end
end

resolution_t(::Type{<:ModConstructExact{T, E, S, P}}) where {T, E, S, P} = resolution_t(P)

resolve(p::ModConstructExact, st) = resolve(p.parser, st)

@autospecialize p function complete(
        p::ModConstructExact{T, E}, st
    ) where {T, E}
    child_res = complete(p.parser, st)
    if is_error(child_res)
        return Result{T, E}'.Err(unwrap_error(child_res))
    else
        val = unwrap(child_res)
        try
            return Result{T, E}'.Ok(_make_exact(T, val))
        catch err
            err isa InterruptException && rethrow()
            return Result{T, E}'.Err(
                ModConstructError(
                    CONSTRUCT_MakeFailed,
                    construct_type_name(T),
                    "Check that field names, field order, and types match the exact constructor."
                )
            )
        end
    end
end
