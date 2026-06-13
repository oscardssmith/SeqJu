# seqju — Progress Note

**Date:** 2026-06-12
**Branch:** `os/seqju` (off `master`)

A snapshot of where the seqju successor-language work stands, so it can be picked
up cleanly later.

## What seqju is

A successor language to Julia: a redesigned **surface syntax** and a restricted,
legible **subset of the type system**, over Julia's existing compiler, runtime,
and dispatch engine. seqju and Julia share the runtime but live in separate
(name-mangled) namespaces, so they interoperate while names need not correspond.

Two goals drive it: (1) remove `Base` cruft that predates Julia's package
manager; (2) simpler parsing with fewer ambiguous cases — bias toward *failing
loud* over silently surprising.

## Design specs (living documents)

- `2026-06-12-seqju-syntax-design.md` — **15 decided syntax items**: blocks
  (`begin…end` only), unified functions (`name(params)::Ret -> body`), Array/List
  split with element-only array literals, juxtaposition (allowed except as a
  divisor; `2(x+1)` is a call not juxtaposition), regularized `where`, `;` roles
  by bracket, exact-arity destructuring, tuples/named-tuples, space-tight adjoint
  `'`, `end`/`begin` in indexing, no trailing-closure sugar (`Fix2` combinator
  replaces `do`), comprehensions, `Union`+`match` sum types, `yield` generators,
  iteration protocol, and `:=`/`=` binding-vs-assignment (removes soft scope).
  Punted: `{}` set/dict literals. Deferred: macros (pending JuliaLowering study).
- `2026-06-12-seqju-type-system-design.md` — restricted-subset principle,
  binding-site rule for type variables, diagonal rule confined to signatures,
  invariant data tuples, signatures distinct from data-tuple types,
  functions-as-type-parameters.

## Parser: `SeqJuSyntax/`

A parser to validate the "cleaner syntax" thesis, **ported from JuliaSyntax**.

- **Stage 1 (done):** faithful JuliaSyntax port renamed to the `SeqJuSyntax`
  module — full lossless green tree (`ParseStream`, `Kind`, `SyntaxNode`,
  tokenizer, parser, literal parsing). Base-integration hooks omitted. Parses
  Julia-as-is; this is the known-good baseline.
- **Stage 2 (in progress):** morph the grammar toward seqju, construct by
  construct, re-greening tests against the green-tree API.
  - **Done:** unified `->` function definitions (emits a `function` node, keeps
    the signature as-is for `call`/`::`); `:=` (already an assignment-precedence
    operator in the port).

Tests: `test/runtests.jl` (port baseline) + `test/test_seqju.jl` (morphed seqju
behaviors). The pre-port prototype's tests are kept as `test/seqju_target_*.jl`
(targets, not run). Run with `julia --project=. test/runtests.jl` from
`SeqJuSyntax/`.

### Earlier prototype (superseded)

Before the port, a from-scratch direct-AST parser validated the first grammar
slice (110 tests). It was replaced by the JuliaSyntax port for full fidelity and
to reach the lossless tree JuliaLowering consumes. Two design decisions came out
of writing it: `2(x+1)` is a call (error), not juxtaposition; and the unified
function form needs no special-casing — it falls out of ordinary precedence.

## Next steps

Remaining stage-2 grammar deltas (each: probe → edit parser/tokenizer → test,
cribbing from JuliaSyntax's `parser.jl`):

- Juxtaposition: number + `(` is a call (not juxtapose); a juxtaposed divisor
  (`1/2x`, `2x\3`) is an error.
- Array literals: comma = dim 2, `;` = dim 1, `;;` = dim 3 (port currently gives
  `vect` + `parameters`); produce `ncat`/rows.
- `=` is assignment-only (drop the short-function-definition form).
- `match` as a contextual keyword (PR JuliaLang/julia#60344 shape).
- `where` regularization (mandatory braces, no stacking, assignment-trap
  forbidden).
- Remove dropped keywords (`function`, `do`, `local`, `global`, `goto`); add
  labeled `break`/`continue`; `begin…end` as the sole block form.

Beyond stage 2: string interpolation/quoting (also unblocks `match` literal
patterns and the deferred macro work), retarget tooling onto the green tree,
then wire toward JuliaLowering. Separately: `Base` cleanup (goal #1, not started)
and the macro system (adopt JuliaLowering's hygienic/provenance "macro2").
