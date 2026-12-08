# Static (juliac/trim) path for or parser internals.

struct ResolvedOrBranch{P, R}
    parser::P
    child::R
end

@wrapped struct SelectedOrBranch{U}
    union::U
end

@generated function _selected_branch_t(::Type{Ps}) where {Ps}
    branches = [:(ResolvedOrBranch{$P, resolution_t($P)}) for P in fieldtypes(Ps)]
    return :(SelectedOrBranch{Union{$(branches...)}})
end

resolution_t(::Type{<:ConstrOr{T, E, S, P}}) where {T, E, S, P} =
    Resolved{_selected_branch_t(P), ConstrOrError}

@generated function _resolve_static_branch(parsers::Ps, branch::OrBranchState{I}) where {Ps, I}
    P = fieldtype(Ps, I)
    return quote
        parser = parsers[$I]
        child = resolve(parser, res_nextstate(branch.success))
        selected = ResolvedOrBranch{$P, resolution_t($P)}(parser, child)
        return Resolved'.Ok(_selected_branch_t($Ps)(selected))
    end
end

function _complete_branch(branch::ResolvedOrBranch, ::ConstrOr{T, E}) where {T, E}
    return Result{T, E}(finish_resolution(branch.parser, branch.child))
end

function complete(p::ConstrOr, selected::SelectedOrBranch)
    return @unionsplit _complete_branch(selected, p)
end
# Uses @generated function for fully unrolled, type-stable branch search.

@generated function _or_parse_impl(
        parsers::PTup, ctx::Context{OrState{U}}, allconsumed, error
    ) where {PTup <: Tuple, U}

    N = fieldcount(PTup)
    E = reduce(joinerr, map(err_t, fieldtypes(PTup)), init = ConstrOrError)

    body = quote
        currctx = ctx
    end

    for i in 1:N
        child_parser_t = fieldtype(PTup, i)
        child_parser_state_t = state_t(child_parser_t)
        child_parser_err_t = err_t(child_parser_t)

        push!(
            body.args, quote
                parser = parsers[$i]::$child_parser_t
                child_state = parser.initialState::$child_parser_state_t
                child_ctx = with_state(currctx, child_state)

                result = parse(parser, child_ctx)::InnerResult{$child_parser_state_t, $child_parser_err_t}
                if !is_error(result) && res_num_consumed(result) > 0
                    parse_ok = unwrap(result)

                    if !parse_ok.counts_as_match
                        #=The child parser succeeded, but not in a way that should count
                    as a semantic match for this `or`. Propagate the updated
                    context and keep looking for a real branch match.=#

                        #=No branch has been selected yet. Propagate the updated
                    context, but leave the `or` state unselected so later
                    branches still get a chance to match semantically.=#

                        push!(allconsumed, res_consumed(parse_ok))
                        currctx = with_state(res_nextctx(parse_ok), state(currctx))
                    else
                        new_innerstate = OrState{$U}'.Selected(InnerOrState{$U}(OrBranchState{$i, $child_parser_state_t}(parse_ok)))
                        newctx = widen_restate(OrState{$U}, res_nextctx(parse_ok), new_innerstate)
                        push!(allconsumed, res_consumed(parse_ok))
                        return OrParseOutcome{OrState{$U}, $E}'.BranchMatch(
                            OrOutcomePayload(newctx, merge(allconsumed), error)
                        )
                    end
                elseif is_error(result)
                    if res_num_consumed(error) < res_num_consumed(result)
                        parse_err = unwrap_error(result)
                        error = InnerFailure{$E}(parse_err)
                    end
                end
            end
        )

    end

    epilogue = quote
        if currctx != ctx
            return OrParseOutcome{OrState{$U}, $E}'.Propagate(OrOutcomePayload(currctx, merge(allconsumed), error))
        end
        return OrParseOutcome{OrState{$U}, $E}'.NoMatch(OrOutcomePayload(currctx, merge(allconsumed), error))
    end

    return quote
        $body
        $epilogue
    end

end


@generated function _or_helpentries_impl(parsers::PTup, rt::OverlayContext) where {PTup <: Tuple}
    ex = quote
        entries = HelpEntry[]
    end
    for (i, type) in enumerate(fieldtypes(PTup))
        push!(
            ex.args,
            :(append!(entries, helpentries(parsers[$i], descend_child(rt))::Vector{HelpEntry}))
        )
    end
    push!(ex.args, :(return entries))
    return ex
end
