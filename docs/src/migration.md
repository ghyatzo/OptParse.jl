# Migration Guide

This guide lists breaking API and behavior changes by version. It shows what to
change in your code when you upgrade OptParse.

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

### `optparse` and `runparse` return status codes

[`optparse`](@ref) and [`runparse`](@ref) return `OptParse.ParseFailed` on a parse
error. `runparse` returns `OptParse.HelpShown` after it prints help. Both values
have type `OptParse.Status`. Use `Int(status)` for the CLI exit code: `2` for a
parse error and `0` for help.

Replace `isnothing(result)` checks for failure or help with `result isa OptParse.Status`.
A successful parser can still return `nothing`. The result API of
[`tryoptparse`](@ref) does not change.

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

### Case-insensitive `choice` returns the listed spelling

[`choice`](@ref) still matches strings without regard to case by default.
It now returns the spelling in the choice list instead of an uppercase string.
For example, `choice("MODE", ["debug", "release"])("DEBUG")` returns a successful
result with `"debug"` instead of `"DEBUG"`.

Update comparisons to use the listed spelling. To keep uppercase results, list
uppercase choices. Enum choices still return enum values.

### Custom parsers resolve state before completion

OptParse now runs `parse`, then `resolve`, then `complete`. The default
`resolve` method passes the state through, so a custom parser can keep its
existing `complete(p, state)` method unless it changes how resolution works.

If your code calls `OptParse.complete(p, raw_state)` directly, use
`OptParse.resolve_and_complete(p, raw_state)` instead. This also applies to
custom wrappers that complete a child from its raw state. If you override
`resolve`, declare its outcome type with `resolution_t` for static composition.
See [the runtime model](development/runtime.md#resolve) for the contract.

[`default`](@ref) and [`optional`](@ref) now use their fallback only when the
child reports that input is absent during resolution. If a custom parser must
support a fallback, report absence from `resolve`. Leave invalid input for
`complete` to report as an error.

### `SumResults.@?` propagates the original error result

`SumResults.@?` now returns the original error result instead of wrapping its
payload in a new `Err`. Its return boundary must accept the same result family
and allow both type parameters to widen. If the enclosing function returns an
unrelated success type, handle the error explicitly and construct the result
for that function. The same-family conversion rule also applies to direct
`convert` calls: each type parameter can widen or replace `Uninit`.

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
