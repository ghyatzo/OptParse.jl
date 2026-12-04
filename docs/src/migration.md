# Migration Guide

This page collects public API renames that are easy to miss when upgrading
OptParse code. OptParse is still experimental, so this guide focuses on
mechanical source changes rather than long compatibility notes. Each section is
named after the version line that introduced the breaking changes.

## 0.5.x

### `path` no longer requires an existing file

[`path`](@ref) now accepts any non-empty filesystem path without checking that
it exists on disk. Use [`file`](@ref) when the input must be an existing file,
or [`directory`](@ref) when it must be an existing directory.

| Old API | Use | Notes |
| --- | --- | --- |
| `path("FILE")` (existing file required) | `file("FILE")` | Validates that the path exists and is a regular file. |
| — | `directory("DIR")` | Validates that the path exists and is a directory. |
| — | `path("OUTPUT")` | Accepts non-empty paths that may not exist yet. |

Before:

```julia
input = option("-i", path("FILE"))
```

After:

```julia
input = option("-i", file("FILE"))
output = option("-o", path("OUTPUT"))
workdir = option("-C", directory("DIR"))
```

### `optparse` and `runparse` no longer return `nothing` on failure or help request
[`optparse`](@ref) and [`runparse`](@ref) no longer return `nothing` on parse failure or an explicit help request. Instead they now return an `OptParse.Status` enum with two values:
- `ParseFailure=2`
- `HelpShown=0`

This allows a caller to differentiate between the two. The two variants have an integer value that
corresponds to the correct return code for a CLI.

Before:
```julia
function @main(ARGS)
    ret = runparse(parser, ARGS)
    isnothing(ret) && return 1

    do_action(ret)
    return 0
end
```

After:
```julia
function @main(ARGS)
    ret = runparse(parser, ARGS)
    ret isa OptParse.Status && return Int(ret)

    do_action(ret)
    return 0
end
```

## 0.4.x

These changes alter the `@parser` macro syntax, the `str` value parser default,
and the low-level error/type interfaces. The parser behavior is unchanged for
code that is updated to the new spellings.

### `@parser` macro

The macro is now applied to a `struct` definition instead of wrapping a
`begin ... end` block. Parser-level description and footer use `@description`
and `@footer` markers inside the body rather than positional string arguments,
and the generated struct subtypes `AbstractLiftedParser`. Retrieve the parser
with [`lift`](@ref) or pass the type directly to the entrypoints.

| Old | New | Notes |
| --- | --- | --- |
| `@parser Config begin ... end` | `@parser struct Config ... end` | Required syntax change. |
| `@parser "desc" Config begin ... end` | `@description "desc"` inside the body | Description marker. |
| `@parser ... begin ... end "footer"` | `@footer "footer"` inside the body | Footer marker. |
| `parser = @parser Config begin ... end` | `parser = lift(Config)` | Or use `optparse(Config, args)` directly. |

Before:

```julia
parser = @parser "Server configuration" Config begin
    "Host"
    host = option("--host", str("HOST"))
    "Port"
    port = option("--port", integer("PORT"))
end "Server configuration parser"
```

After:

```julia
@parser struct Config
    @description "Server configuration"
    "Host"
    host = option("--host", str("HOST"))
    "Port"
    port = option("--port", integer("PORT"))
    @footer "Server configuration parser"
end

# Retrieve the parser for composition:
parser = lift(Config)
# Or pass the type directly to the entrypoints:
optparse(Config, args)
```

Bare strings inside the body are now reserved for field briefs and must be
immediately followed by a field assignment. For parser-level prose, use
`@description` or `@footer`.

### `str` rejects empty strings by default

`str()` now rejects empty-string input. Pass `allow_empty = true` to restore the
old behavior.

```julia
# Old: accepted ""
name = str("NAME")

# New: rejects "" unless explicitly allowed
name = str("NAME"; allow_empty = true)
```

## 0.3.x

These changes rename public constructors and keywords, but keep the underlying
parser behavior the same.

### Entry Points

| Old API | Use | Notes |
| --- | --- | --- |
| `argparse(parser, argv)` | `optparse(parser, argv)` | High-level parsing entrypoint. See current [error handling](guide.md#Parsing-and-errors). |
| `tryargparse(parser, argv)` | `tryoptparse(parser, argv)` | Lower-level non-throwing parse entrypoint. |
| `resulttype(parser)` | `valuetype(parser)` | Output-type introspection helper. |
| `gate(...)` | `switch(...)` | Required presence parser. |

### Constructors

| Old API | Use | Notes |
| --- | --- | --- |
| `object((...))` | `record(; ...)` | Builds a named-tuple parser. |

Before:

```julia
parser = object((
    host = option("--host", str("HOST")),
    port = option("--port", integer("PORT")),
))
```

After:

```julia
parser = record(;
    host = option("--host", str("HOST")),
    port = option("--port", integer("PORT")),
)
```

### Repetition

| Old API | Use | Notes |
| --- | --- | --- |
| `multiple(p)` | `many(p)` | Zero or more matches. |
| `multiple(p; min = 0)` | `many(p)` | Zero or more matches. |
| `multiple(p; min = 1)` | `many1(p)` | One or more matches. |
| `multiple(p; min = lo, max = hi)` | `repeated(p; min = lo, max = hi)` | Explicit bounded repetition. |

Before:

```julia
packages = multiple(arg(str("PACKAGE")))
files = multiple(arg(str("FILE")); min = 1)
includes = multiple(option("-I", str("DIR")); min = 1, max = 3)
```

After:

```julia
packages = many(arg(str("PACKAGE")))
files = many1(arg(str("FILE")))
includes = repeated(option("-I", str("DIR")); min = 1, max = 3)
```

Use `many` when an empty vector is valid, `many1` when at least one match is
required, and `repeated` when the bounds should be visible at the call site.

### Keyword Arguments

| Old keyword | Use | Applies to |
| --- | --- | --- |
| `caseInsensitive` | `case_insensitive` | [`choice`](@ref) |
| `allowInfinity` | `allow_infinity` | [`flt`](@ref), [`flt32`](@ref), [`flt64`](@ref) |
| `allowNan` | `allow_nan` | [`flt`](@ref), [`flt32`](@ref), [`flt64`](@ref) |
| `allowedVersions` | `allowed_versions` | [`uuid`](@ref) |

Before:

```julia
mode = choice("MODE", ["debug", "release"]; caseInsensitive = true)
ratio = flt("RATIO"; allowInfinity = true, allowNan = false)
id = uuid("ID"; allowedVersions = [4])
```

After:

```julia
mode = choice("MODE", ["debug", "release"]; case_insensitive = true)
ratio = flt("RATIO"; allow_infinity = true, allow_nan = false)
id = uuid("ID"; allowed_versions = [4])
```

## 0.2.x

The `0.2.0` changelog introduced several public API renames.

| Old API | Use | Notes |
| --- | --- | --- |
| `argument(...)` | `arg(...)` | Positional argument parser. |
| `withDefault(p, value)` | `default(p, value)` | Default-value modifier. |
| `switch(...)` | `flag(...)` | Optional boolean flag that defaults to `false`. |
| `flag(...)` | `gate(...)` | Required presence parser. Renamed again to `switch(...)` in `0.3.x`. |
| `objmerge(...)` | `combine(...)` | Merge record-like parser groups. |
| `tup(...)` | `sequence(...)` | Ordered tuple parser. |
| `cmd(...)` | `command(...)` | The temporary `command` to `cmd` rename was reverted. |

The `flag` and `gate` rename is the only entry in this table where semantics can
be confused by the old name. If the old parser represented an optional boolean,
use `flag`. If it represented a required presence check, use `gate` for `0.2.x`
or `switch` for `0.3.x`.
