# Parser resolution

Parsing records what happened on the command line. Resolution selects a state. Completion runs on the outer parser and converts the selected state to a value or an error.

- `Resolved(state)` makes the choice final. The state may represent invalid input. A fallback cannot discard it.
- `Unresolved(diagnostic)` lets an enclosing parser supply a fallback. Without a fallback, the caller receives the diagnostic from the last unavailable source.

For `option(...) |> fromenv("TESTENV") |> default(20)`, an explicit option wins, even when invalid. Otherwise, resolution reads `TESTENV` once. A set variable wins, including an empty string. Only an unset variable allows the literal default. Completion validates the selected environment string without printing it on error.

Resolution follows parser nesting; it does not rank a list of candidates. A parser that transforms values can forward resolution and transform only the successful result of child completion. Thus a default outside a future `map` bypasses the transformation; a default inside `map` does not. No map modifier is required by this design.

A constructor must distinguish absence of the whole from absence of a field. An untouched record whose fields all supply defaults can complete successfully. A partially supplied record claims the input: a missing required field must fail rather than select an outer default. Token count alone cannot make this distinction.

Migration must preserve both specialization modes and existing parsers that implement only `complete`. Resolution does not recover from parse errors, retry invalid sources, or change alternative selection during parsing.
