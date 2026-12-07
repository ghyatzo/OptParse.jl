struct ModHelp{T, E, S, P, R} <: AbstractParser{T, E, S, P, R}
    initialState::S
    parser::P
    info::HelpInfo
end

ModHelp(parser::P, info::HelpInfo) where {P <: AbstractParser} =
    ModHelp{
    val_t(P),
    err_t(P),
    state_t(P),
    P,
    priority(P),
}(parser.initialState, parser, info)

ModHelp(parser::ModHelp, info::HelpInfo) =
    ModHelp(parser.parser, merge_helpinfo(parser.info, info))

@autospecialize p function usage(p::ModHelp{T, E, S, P}) where {T, E, S, P <: AbstractParser{T, E, S}}
    child_usage = usage(p.parser)::UsageNode
    return ishidden(p.info) ? UsageHidden(child_usage) : child_usage
end

@autospecialize p function helpentries(p::ModHelp{T, E, S, P}, rt::OverlayContext) where {T, E, S, P <: AbstractParser{T, E, S}}
    parser = p.parser::P
    return ishidden(p.info) ? HelpEntry[] :
        helpentries(parser, with_helpinfo(rt, p.info))::Vector{HelpEntry}
end

@autospecialize p ctx function focused_helpdoc(
        p::ModHelp{T, E, S, P},
        ctx::Context{S},
        prefix::Vector{String},
        rt::OverlayContext
    )::HelpDoc where {T, E, S, P <: AbstractParser{T, E, S}}
    info = p.info
    parser = p.parser::P
    info.hidden && return HelpDoc(
        prefix,
        UsageHidden(usage(p.parser)::UsageNode),
        info,
        helpentries(parser, with_helpinfo(rt, info))::Vector{HelpEntry}
    )
    return focused_helpdoc(parser, ctx, prefix, with_helpinfo(rt, info))::HelpDoc
end

@autospecialize p ctx function parse(
        p::ModHelp{T, E, S, P},
        ctx::Context{S}
    ) where {T, E, S, P <: AbstractParser{T, E, S}}
    parser = p.parser::P
    return parse(parser, ctx)
end

resolution_t(::Type{<:ModHelp{T, E, S, P}}) where {T, E, S, P} = resolution_t(P)


resolve(p::ModHelp, st) = resolve(p.parser, st)
complete(p::ModHelp, st) = complete(p.parser, st)
