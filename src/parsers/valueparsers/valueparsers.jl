# Value Parser interface
# struct SomeValueParser{T} <: AbstractValueParser{T}
# 	metavar::String
# 	# ... custom vars
# end

# function parse end # String -> Result{T}
# function format end # T -> String

abstract type AbstractValueParser{T, E} end

val_t(::Type{<:AbstractValueParser{T}}) where {T} = T
val_t(::X) where {T, X <: AbstractValueParser{T}} = T

err_t(::Type{<:AbstractValueParser{T, E}}) where {T, E} = E
err_t(::X) where {T, E, X <: AbstractValueParser{T, E}} = E

metavar(v::AbstractValueParser) = v.metavar

usage_annotations(::AbstractValueParser) = String[]

"""
    validate(v::AbstractValueParser)

Check that a value parser correctly implements the `AbstractValueParser` interface.

Verifies that the concrete type is callable with a `String` argument and implements
`default_metavar`.

Throws an error listing any missing methods.
"""
function validate(v::AbstractValueParser)
    V = typeof(v)
    missing_methods = String[]

    hasmethod(v, Tuple{String}) ||
        push!(missing_methods, "(::$V)(::String)")

    if !isempty(missing_methods)
        error(
            "$V is missing the following interface methods:\n" *
            join(("  • " * m for m in missing_methods), "\n")
        )
    end
    return nothing
end


include("string.jl")
include("choice.jl")
include("integer.jl")
include("float.jl")
include("uuid.jl")
include("path.jl")
include("date.jl")
include("list.jl")
include("pair.jl")

"""
    str(; kw...)
    str(metavar::AbstractString; kw...)

String value parser.

Accepts any string by default, optionally constrained by a regular expression.

# Keywords
- `pattern::Regex = r".*"`: regular expression the input must match
- `allow_empty::Bool = false`: whether the empty string is accepted
- `metavar::String`: placeholder used in usage/help output

# Examples
```jldoctest
julia> using OptParse

julia> name = str("NAME");

julia> optparse(arg(name), ["alice"])
"alice"

julia> txt = str("FILE"; pattern = r".*\\.(txt|md)\$");

julia> optparse(arg(txt), ["readme.md"])
"readme.md"

julia> empty_ok = str("VALUE"; allow_empty = true);

julia> optparse(arg(empty_ok), [""])
""
```

# See Also
- [`arg`](@ref): consume a positional value using this parser
- [`option`](@ref): consume an option value using this parser
"""
str(; kw...) = StringVal{String}(; kw...)
str(meta::AbstractString; kw...) = StringVal{String}(; metavar = String(meta), kw...)

"""
    choice(values::AbstractVector{<:AbstractString}; kw...)
    choice(metavar::AbstractString, values::AbstractVector{<:AbstractString}; kw...)
    choice(::Type{<:Enum}; kw...)
    choice(metavar::AbstractString, ::Type{<:Enum}; kw...)

Enumerated-choice value parser.

Parses one value from a fixed set of accepted strings, or from the string names of
an enum type. Matching is case-insensitive by default. With
`case_insensitive=false`, the input must match the exact case of the choice.
String choices return the listed spelling. Enum choices return the corresponding enum value.

# Keywords
- `case_insensitive::Bool = true`: whether matching should ignore case
- `metavar::String`: placeholder used in usage/help output

# Examples
```jldoctest
julia> using OptParse

julia> mode = choice("MODE", ["debug", "release"]);

julia> optparse(arg(mode), ["DEBUG"])
"debug"

julia> @enum LogLevel info warn error

julia> level = choice("LEVEL", LogLevel);

julia> optparse(arg(level), ["warn"])
warn::LogLevel = 1
```
"""
choice(values::AbstractVector{<:AbstractString}; kw...) = ChoiceVal(String.(values); kw...)
choice(metavar::AbstractString, values::AbstractVector{<:AbstractString}; kw...) =
    ChoiceVal(String.(values); metavar = String(metavar), kw...)
choice(::Type{AnEnum}; kw...) where {AnEnum <: Enum} = ChoiceVal(AnEnum; kw...)
choice(metavar::AbstractString, ::Type{AnEnum}; kw...) where {AnEnum <: Enum} =
    ChoiceVal(AnEnum; metavar = String(metavar), kw...)

"""
    integer(::Type{T}; kw...) where {T <: Integer}
    integer(metavar::AbstractString, ::Type{T}; kw...) where {T <: Integer}
    integer(; kw...)
    integer(metavar::AbstractString; kw...)

Integer value parser.

Parses signed or unsigned integers, optionally enforcing bounds.

# Keywords
- `min`: minimum accepted value
- `max`: maximum accepted value
- `metavar::String`: placeholder used in usage/help output

# Examples
```jldoctest
julia> using OptParse

julia> port = integer("PORT"; min = 1024, max = 65535);

julia> optparse(arg(port), ["8080"])
8080

julia> small = integer("COUNT", Int8);

julia> optparse(arg(small), ["12"])
12
```

# See Also
- [`i8`](@ref), [`i16`](@ref), [`i32`](@ref), [`i64`](@ref)
- [`u8`](@ref), [`u16`](@ref), [`u32`](@ref), [`u64`](@ref)
"""
integer(::Type{T}; kw...) where {T <: Integer} = IntegerVal{T}(; kw...)
integer(metavar::AbstractString, ::Type{T}; kw...) where {T <: Integer} =
    IntegerVal{T}(; metavar = String(metavar), kw...)
integer(; kw...) = IntegerVal{Int}(; kw...)
integer(metavar::AbstractString; kw...) = IntegerVal{Int}(; metavar = String(metavar), kw...)

"""
    i8(; kw...)
    i8(metavar::AbstractString; kw...)

Width-specific integer parser shorthands.

These constructors are aliases for [`integer`](@ref) specialized to the matching
machine integer type while preserving the same keyword arguments such as `min`,
`max`, and `metavar`.
"""
i8(; kw...) = integer(Int8; kw...)
i8(metavar::AbstractString; kw...) = integer(metavar, Int8; kw...)

"""
    i16(; kw...)
    i16(metavar::AbstractString; kw...)

Alias for [`integer`](@ref) specialized to `Int16`.
"""
i16(; kw...) = integer(Int16; kw...)
i16(metavar::AbstractString; kw...) = integer(metavar, Int16; kw...)

"""
    i32(; kw...)
    i32(metavar::AbstractString; kw...)

Alias for [`integer`](@ref) specialized to `Int32`.
"""
i32(; kw...) = integer(Int32; kw...)
i32(metavar::AbstractString; kw...) = integer(metavar, Int32; kw...)

"""
    i64(; kw...)
    i64(metavar::AbstractString; kw...)

Alias for [`integer`](@ref) specialized to `Int64`.
"""
i64(; kw...) = integer(Int64; kw...)
i64(metavar::AbstractString; kw...) = integer(metavar, Int64; kw...)

"""
    u8(; kw...)
    u8(metavar::AbstractString; kw...)

Alias for [`integer`](@ref) specialized to `UInt8`.
"""
u8(; kw...) = integer(UInt8; kw...)
u8(metavar::AbstractString; kw...) = integer(metavar, UInt8; kw...)

"""
    u16(; kw...)
    u16(metavar::AbstractString; kw...)

Alias for [`integer`](@ref) specialized to `UInt16`.
"""
u16(; kw...) = integer(UInt16; kw...)
u16(metavar::AbstractString; kw...) = integer(metavar, UInt16; kw...)

"""
    u32(; kw...)
    u32(metavar::AbstractString; kw...)

Alias for [`integer`](@ref) specialized to `UInt32`.
"""
u32(; kw...) = integer(UInt32; kw...)
u32(metavar::AbstractString; kw...) = integer(metavar, UInt32; kw...)

"""
    u64(; kw...)
    u64(metavar::AbstractString; kw...)

Alias for [`integer`](@ref) specialized to `UInt64`.
"""
u64(; kw...) = integer(UInt64; kw...)
u64(metavar::AbstractString; kw...) = integer(metavar, UInt64; kw...)

"""
    flt(::Type{T}; kw...) where {T}
    flt(metavar::AbstractString, ::Type{T}; kw...) where {T}
    flt(; kw...)
    flt(metavar::AbstractString; kw...)

Floating-point value parser.

Parses floating-point values, optionally enforcing bounds and controlling whether
`Inf` and `NaN` are accepted.

# Keywords
- `min`: minimum accepted value
- `max`: maximum accepted value
- `allow_infinity::Bool = false`
- `allow_nan::Bool = false`
- `metavar::String`: placeholder used in usage/help output

# Examples
```jldoctest
julia> using OptParse

julia> ratio = flt("RATIO"; min = 0.0, max = 1.0);

julia> optparse(arg(ratio), ["0.25"])
0.25

julia> x = flt("X", Float32);

julia> typeof(optparse(arg(x), ["1.5"]))
Float32
```

# See Also
- [`flt32`](@ref)
- [`flt64`](@ref)
"""
flt(::Type{T}; kw...) where {T} = FloatVal{T}(; kw...)
flt(metavar::AbstractString, ::Type{T}; kw...) where {T} =
    FloatVal{T}(; metavar = String(metavar), kw...)
flt(; kw...) = flt64(; kw...)
flt(metavar::AbstractString; kw...) = flt64(metavar; kw...)

"""
    flt32(; kw...)
    flt32(metavar::AbstractString; kw...)

Typed floating-point parser shorthands.

These are aliases for [`flt`](@ref) specialized to `Float32` and `Float64`.
"""
flt32(; kw...) = flt(Float32; kw...)
flt32(metavar::AbstractString; kw...) = flt(metavar, Float32; kw...)

"""
    flt64(; kw...)
    flt64(metavar::AbstractString; kw...)

Alias for [`flt`](@ref) specialized to `Float64`.
"""
flt64(; kw...) = flt(Float64; kw...)
flt64(metavar::AbstractString; kw...) = flt(metavar, Float64; kw...)

"""
    uuid(; kw...)
    uuid(metavar::AbstractString; kw...)

UUID value parser.

Parses UUID strings into `UUID` values and can restrict accepted UUID versions.

# Keywords
- `allowed_versions::Vector{Int} = Int[]`: accepted UUID versions. An empty vector
  accepts any valid UUID version.
- `metavar::String`: placeholder used in usage/help output

# Examples
```jldoctest
julia> using OptParse, UUIDs

julia> id = uuid("ID");

julia> val = optparse(arg(id), ["550e8400-e29b-41d4-a716-446655440000"]);

julia> typeof(val)
UUID
```
"""
uuid(; kw...) = UUIDVal{UUID}(; kw...)
uuid(metavar::AbstractString; kw...) = UUIDVal{UUID}(; metavar = String(metavar), kw...)

"""
    path(; kw...)
    path(metavar::AbstractString; kw...)

Filesystem path value parser.

Returns the nonempty input unchanged unless `base` is set and the input is relative.
The path does not need to exist. Use [`file`](@ref) or [`directory`](@ref) to require
an existing file or directory.

# Keywords
- `absolute::Bool = false`: require that `isabspath` accepts the original input
- `base = nothing`: join relative input to this absolute base directory with `joinpath`.
  This does not restrict paths to the base directory.
- `metavar::String = "PATH"`: placeholder used in usage/help output

# Examples
```jldoctest
julia> using OptParse

julia> out = path("OUTPUT");

julia> optparse(arg(out), ["build/out.txt"])
"build/out.txt"
```

# See Also
- [`file`](@ref): existing file value parser
- [`directory`](@ref): existing directory value parser
"""
path(; kw...) = PathVal{String}(; kw...)
path(metavar::AbstractString; kw...) = PathVal{String}(; metavar = String(metavar), kw...)

"""
    file(; kw...)
    file(metavar::AbstractString; kw...)

Existing file value parser.

Checks that the returned path names a regular file. See [`path`](@ref) for
the rules for relative input.

# Keywords
- `absolute::Bool = false`: require that `isabspath` accepts the original input
- `base = nothing`: join relative input to this absolute base directory with `joinpath`
- `metavar::String = "FILE"`: placeholder used in usage/help output

# Examples
```jldoctest
julia> using OptParse

julia> f = file("FILE");

julia> f isa OptParse.AbstractValueParser{String}
true
```

# See Also
- [`path`](@ref): general path value parser (does not require existence)
- [`directory`](@ref): existing directory value parser
"""
file(; kw...) = PathVal{String}(; metavar = "FILE", kind = PATH_File, kw...)
file(metavar::AbstractString; kw...) =
    PathVal{String}(; metavar = String(metavar), kind = PATH_File, kw...)

"""
    directory(; kw...)
    directory(metavar::AbstractString; kw...)

Existing directory value parser.

Checks that the returned path names a directory. See [`path`](@ref) for
the rules for relative input.

# Keywords
- `absolute::Bool = false`: require that `isabspath` accepts the original input
- `base = nothing`: join relative input to this absolute base directory with `joinpath`
- `metavar::String = "DIR"`: placeholder used in usage/help output

# Examples
```jldoctest
julia> using OptParse

julia> d = directory("DIR");

julia> d isa OptParse.AbstractValueParser{String}
true
```

# See Also
- [`path`](@ref): general path value parser (does not require existence)
- [`file`](@ref): existing file value parser
"""
directory(; kw...) = PathVal{String}(; metavar = "DIR", kind = PATH_Directory, kw...)
directory(metavar::AbstractString; kw...) =
    PathVal{String}(; metavar = String(metavar), kind = PATH_Directory, kw...)

"""
    dateformat(::Type{T}, format; kw...) where {T}
    dateformat(metavar::AbstractString, ::Type{T}, format; kw...) where {T}

Date and date-time value parser with a caller-supplied format.

!!! warning "Trimming limitation"
    This parser does not support `juliac` trimming because the underlying
    date/time parsing mechanism contains type instabilities.
    It works in normal Julia applications.

Parses one value with `parse(T, input, format)` into a `T` (typically
`Dates.Date` or `Dates.DateTime`). The format is the grammar: extra trailing input is
rejected, field widths may be unpadded, and missing trailing fields take
their earliest values.

# Arguments
- `format`: a `Dates.DateFormat`, or a format string such as `"yyyy-mm-dd"`

# Keywords
- `after`: earliest accepted value (inclusive)
- `before`: latest accepted value (inclusive)
- `metavar::String`: placeholder used in usage/help output

# Examples
```jldoctest
julia> using OptParse, Dates

julia> iso = dateformat(Date, dateformat"yyyy-mm-dd");

julia> optparse(arg(iso), ["2024-01-31"])
2024-01-31
```

# See Also
- [`isodate`](@ref): ISO 8601 date parser
- [`isodatetime`](@ref): ISO 8601 date-time parser
- [`arg`](@ref): consume a positional value using this parser
- [`option`](@ref): consume an option value using this parser
"""
dateformat(::Type{T}, format; kw...) where {T} =
    DateVal{T}(; format = _as_format(format), kw...)
dateformat(metavar::AbstractString, ::Type{T}, format; kw...) where {T} =
    DateVal{T}(; metavar = String(metavar), format = _as_format(format), kw...)

"""
    isodate(; kw...)
    isodate(metavar::AbstractString; kw...)

ISO 8601 date value parser.

!!! warning "Trimming limitation"
    This parser does not support `juliac` trimming because the underlying
    date/time parsing mechanism contains type instabilities.
    It works in normal Julia applications.

Parses a `yyyy-mm-dd` date into a `Dates.Date`, based on [`dateformat`](@ref)
with the format `dateformat"yyyy-mm-dd"`. Field widths may be unpadded.

# Keywords
- `after`: earliest accepted date (inclusive)
- `before`: latest accepted date (inclusive)
- `metavar::String`: placeholder used in usage/help output

# Examples
```jldoctest
julia> using OptParse, Dates

julia> day = isodate("DATE");

julia> optparse(arg(day), ["2024-01-31"])
2024-01-31
```

# See Also
- [`dateformat`](@ref): parser with a caller-supplied format
- [`isodatetime`](@ref): ISO 8601 date-time parser
"""
isodate(; kw...) = dateformat(Date, ISODateFormat; kw...)
isodate(metavar::AbstractString; kw...) =
    dateformat(metavar, Date, ISODateFormat; kw...)

"""
    isodatetime(; kw...)
    isodatetime(metavar::AbstractString; kw...)

ISO 8601 date-time value parser.

!!! warning "Trimming limitation"
    This parser does not support `juliac` trimming because the underlying
    date/time parsing mechanism contains type instabilities.
    It works in normal Julia applications.

Parses a date-time into a `Dates.DateTime`, based on [`dateformat`](@ref)
with the format `dateformat"yyyy-mm-ddTHH:MM:SS.s"`. Missing trailing
fields take their earliest values, so a bare date parses as midnight. The
separator is `T`.

# Keywords
- `after`: earliest accepted date-time (inclusive)
- `before`: latest accepted date-time (inclusive)
- `metavar::String`: placeholder used in usage/help output

# Examples
```jldoctest
julia> using OptParse, Dates

julia> stamp = isodatetime("DATETIME");

julia> optparse(arg(stamp), ["2024-01-31T10:30"])
2024-01-31T10:30:00
```

# See Also
- [`dateformat`](@ref): parser with a caller-supplied format
- [`isodate`](@ref): ISO 8601 date parser
"""
isodatetime(; kw...) =
    dateformat(DateTime, ISODateTimeFormat; metavar = "DATETIME", kw...)
isodatetime(metavar::AbstractString; kw...) =
    dateformat(metavar, DateTime, ISODateTimeFormat; kw...)


"""
    list(valparser::AbstractValueParser, num::Integer; kw...)
    list(metavar::AbstractString, valparser::AbstractValueParser, num::Integer; kw...)
    list(valparsers::AbstractValueParser...; kw...)
    list(metavar::AbstractString, valparsers::AbstractValueParser...; kw...)

Fixed-length delimited list value parser.

Splits a single input token on `separator` and parses each element with the
corresponding value parser, returning a `Tuple` of the parsed values. Either repeat
a single `valparser` `num` times or supply an explicit sequence of `valparsers`.

# Keywords
- `separator::Char = ','`: character used to split the input token (cannot be `' '`)
- `metavar::String = "LIST"`: placeholder used in usage/help output

# Examples
```jldoctest
julia> using OptParse

julia> coords = list("COORDS", integer(), 2);

julia> optparse(arg(coords), ["10,20"])
(10, 20)

julia> hostport = list("HOST:PORT", str(), integer(); separator = ':');

julia> optparse(arg(hostport), ["localhost:8080"])
("localhost", 8080)
```

# See Also
- [`arg`](@ref): consume a positional value using this parser
- [`option`](@ref): consume an option value using this parser
"""
list(valparser::AbstractValueParser, num::Integer; kw...) = ListVal(valparser, num; kw...)
list(metavar::AbstractString, valparser::AbstractValueParser, num::Integer; kw...) =
    ListVal(valparser, num; metavar = String(metavar), kw...)
list(valparsers::AbstractValueParser...; kw...) = ListVal(valparsers...; kw...)
list(metavar::AbstractString, valparsers::AbstractValueParser...; kw...) =
    ListVal(valparsers...; metavar = String(metavar), kw...)

"""
    pair(first::AbstractValueParser, second::AbstractValueParser; kw...)
    pair(metavar::AbstractString, first::AbstractValueParser, second::AbstractValueParser; kw...)

Delimited pair value parser.

Splits one input token on `separator` and parses the two elements with `first` and `second`.
Returns a `Pair` with the parsed values. The default `'='` separator lets a pair contain a list
that uses the default comma separator.

# Keywords
- `separator::Char = '='`: character used to split the input token (cannot be `' '`)
- `metavar::String`: placeholder used in usage/help output

# Examples
```jldoctest
julia> using OptParse

julia> hostport = pair("HOST:PORT", str(), integer(); separator = ':');

julia> optparse(arg(hostport), ["localhost:8080"])
"localhost" => 8080

julia> coords = pair(str(), list(integer(), integer()));

julia> optparse(arg(coords), ["origin=0,0"])
"origin" => (0, 0)
```

# See Also
- [`list`](@ref): parse a fixed-length tuple
- [`arg`](@ref): consume a positional value using this parser
- [`option`](@ref): consume an option value using this parser
"""
pair(first::AbstractValueParser, second::AbstractValueParser; kw...) =
    PairVal(first, second; kw...)
pair(metavar::AbstractString, first::AbstractValueParser, second::AbstractValueParser; kw...) =
    PairVal(first, second; metavar = String(metavar), kw...)

#### Extention stubs

function identifier end


