@enum StringErrCode::UInt8 begin
    STRING_InvalidPattern
    STRING_IsEmpty
end

struct StringValError <: AbstractParseError
    code::StringErrCode
    token::String
    pattern::String
end

function render_error(io::IO, err::StringValError)
    return if err.code == STRING_InvalidPattern
        print(io, "Expected a string matching the pattern $(err.pattern), got $(err.token)")
    elseif err.code == STRING_IsEmpty
        print(io, "Only non empty strings are allowed. Use str(allow_empty=true), if needed.")
    else
        @assert false "unreachable"
    end
end

@kwdef struct StringVal{T} <: AbstractValueParser{T, StringValError}
    metavar::String = "STRING"
    pattern::Regex = r".*"
    allow_empty::Bool = false
end

(s::StringVal)(input::AbstractString) = let
    m = match(s.pattern, input)
    isnothing(m) && return Result{String, StringValError}'.Err(
        StringValError(STRING_InvalidPattern, input, string(s.pattern))
    )

    if isempty(input) && !s.allow_empty
        return Result{String, StringValError}'.Err(
            StringValError(STRING_IsEmpty, "", "")
        )
    end
    return Result{String, StringValError}'.Ok(strip(String(input)))
end
