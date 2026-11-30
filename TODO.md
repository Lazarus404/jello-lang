# Not Yet Implemented

This list records language forms that the compiler or documentation explicitly describes as not
supported yet. The last section records compiler bugs and oddities found while checking JellyBaby (new book compiler) against `jelloc`.

## Expressions and calls

- Implement `await` expressions. The parser accepts them, but semantic checking reports `E0900` (`jelloc/tests/e2e/programs/diagnostics/unsupported_await.jello`).
- Support spread arguments in calls such as `Math.max(...values)`. They currently report `a spread here is not supported yet` (`jelloc/tests/e2e/programs/spread/builtin.jello`).
- Allow calling arbitrary function-valued expressions directly. They currently must first be bound to a name (`jelloc/src/frontend/semantics/Aggregates.jello:1631`).
- Support type application outside a call. Semantic checking currently reports `E0900` (`jelloc/src/frontend/semantics/TypeCheck.jello:3809`).
- Support `with` where it appears in an expression context. Semantic checking currently reports `E0900` (`jelloc/src/frontend/semantics/TypeCheck.jello:3811`).

## Assignment and aggregates

- Support assignment through a member followed by an index, for example `o.items[1] = value` (`jelloc/itests/syntax/index_assign_member.jello`).
- Support spread fields in `bytes-layout` values passed to `.pack` (`jelloc/itests/typedef/bytes_layout_pack_spread.jello`).
- Add the remaining compound assignment operators. Only `+=`, `-=`, `*=`, and `/=` are currently accepted; `%=` is explicitly rejected (`jelloc/itests/syntax/unsupported_compound.jello`).

## Patterns and declarations

- Support regexp patterns in `with` clauses (`jelloc/itests/with/regexp_in_clause.jello`).
- Support exported generic prototypes. They currently desugar to an unsupported exported templated binding (`jelloc/itests/prototype/export_generic.jello`).

## Native functions

- Allow a name introduced by `load` to be called directly. It currently requires an intermediate typed function binding (`docs/05-modules.md:296`).
- Allow typed native bindings to be assigned, passed, or stored as function values. They can currently only be called; wrapping one in a Jello function is the documented workaround (`docs/05-modules.md:305`).

## Bugs and oddities

- Release the compiler fixes below. They are in the sources and the committed seed, but not in a release.
  - A top-level statement after `throw` or after `while (true) { }` crashed with `internal error: invalid HIR` (exit 3). It now gives E0701 `unreachable statement`, as it already did inside a function.
  - `{ break; 1 } == { break; 2 }` trapped `BOUNDS`. It now gives E0500 `cannot compare Null with Null`.
  - A failed `return` or `throw` now ends its path, as a valid one does, so `try { throw 5; } catch (e) { return e + 1; }` no longer also reports `function can fall through without a value of type I32 [E0400]` at `fn`.
  - Duplicate field names in an enum case (E0302) and an empty enum (E0100) are now rejected, as is a type, declared or imported under an alias, that takes a builtin scalar's name such as `I32`, or a generic type named `Array`, `List` or `Tuple` (E0302). A non-generic `Array`, `List`, `Atom` or `ByteBuffer` may still be declared, since the declared type hides the builtin.
  - What a block learns about null now holds after it where every path past it learnt it: after a block statement, after a statement `if` (or `if let`) whose branches both learnt it, and after a `try` whose catch leaves. Reads there compile to `unwrap.known` instead of a checked `unwrap`.
- Bring JellyBaby in line after the release. Its corpus runs the installed `jelloc`, so these wait for it: add `0815-compare-no-values` (`3:11: cannot compare Null with Null [E0500]`); end the path at a failed `return` or `throw`, which changes `1614-return-in-catch`; reject the declarations above; and keep narrowings past blocks, which changes its `--hir` output to match.
