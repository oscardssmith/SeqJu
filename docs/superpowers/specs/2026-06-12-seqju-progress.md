# seqju — Progress Note

**Date:** 2026-06-12 (updated 2026-06-13)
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
  **Item 16 (module system)** points to its own doc (below). Punted: `{}` set/dict
  literals. Deferred: macros (pending JuliaLowering study).
- `2026-06-12-seqju-type-system-design.md` — restricted-subset principle,
  binding-site rule for type variables, diagonal rule confined to signatures,
  invariant data tuples, signatures distinct from data-tuple types,
  functions-as-type-parameters.
- `2026-06-12-seqju-module-system-design.md` — `import` removed (one `using`
  construct, soft `export` gate); cross-module method extension requires
  qualifying the definition (`Mod.f(x) -> …`), silent shadowing is a loud error;
  `include` removed in favor of **file = module** with declared `module foo`
  submodules and an explicit `part foo` flat-module opt-in; dotted-relative
  addressing; gather-first ordering + dependency-graph init + Racket-style phases
  for macro ordering; binding-laziness extent left open (REPL struct/const
  redefinition is a required deliverable). Takes the Racket branch of the Lisp
  module heritage rather than Julia's inherited Common Lisp package model. This is
  a **design only** — mostly lowering/runtime, not yet implemented in the parser.

## Parser: `SeqJuSyntax/`

A parser to validate the "cleaner syntax" thesis, **ported from JuliaSyntax**.

- **Stage 1 (done):** faithful JuliaSyntax port renamed to the `SeqJuSyntax`
  module — full lossless green tree (`ParseStream`, `Kind`, `SyntaxNode`,
  tokenizer, parser, literal parsing). Base-integration hooks omitted. Parses
  Julia-as-is; this is the known-good baseline.
- **Stage 2 (in progress):** morph the grammar toward seqju, construct by
  construct, re-greening tests against the green-tree API. **Done:**
  - **Item 1** — unified `->` function definitions (emits a `function` node;
    `=` is assignment-only with the short-function form removed). Assignment
    targets are validated as lvalues **at parse time** (seqju checks earlier than
    Julia's lowering): `f(x) = …`, `a + b = 3`, `1 = 2` are loud errors.
  - **Item 2** — array literals rebuilt from scratch: one `array` head, one
    uniform `row` grouping, each tagged with its dimension in a numeric flag
    (comma=2, `;`=1, `;;`=3, …); no whitespace significance, no value-dependent
    concatenation. No typed-array syntax — `T[...]` is `ref`, typed construction
    is `getindex(::Type{T}, …)` in lowering.
  - **Item 3** — juxtaposition: number + `(` is a call (calling a literal is an
    error); a juxtaposed divisor (`1/2x`, `1//2x`, `2x\3`) is an error.
  - **Item 4** — `where` regularized: mandatory braces, no stacking, comma-list
    type-var contents; the assignment trap is covered by the lvalue check. Also
    fixed a pre-existing gap so where-constrained definitions parse.
  - **Item 6** — `function`/`do`/`local`/`global` removed (now plain
    identifiers); labeled `break`/`continue` enabled (un-gated 1.14 feature);
    `begin…end` is the sole block form and parens are never blocks (`;` in parens
    is a named section). `goto` needs no parser change (it's macros).
  - **Item 15** — `:=` binding introduction (assignment-precedence in the port).
  - **Pruning:** all brackets are now whitespace-insensitive, which let the
    inherited whitespace-significant concatenation parser be deleted
    (`parse_vect`/`parse_array`/`parse_array_inner`/`parse_array_separator`/
    `emit_braces`, ~244 net lines); `parse_cat` is now a thin wrapper. Brace-cat
    `{...}` is kept (reserved, not lowered) but is also whitespace-insensitive.

Tests: `test/runtests.jl` (port baseline) + `test/test_seqju.jl` (morphed seqju
behaviors, 74 passing). The pre-port prototype's tests are kept as
`test/seqju_target_*.jl` (targets, not run). Run with
`julia --project=. test/runtests.jl` from `SeqJuSyntax/`.

### Earlier prototype (superseded)

Before the port, a from-scratch direct-AST parser validated the first grammar
slice (110 tests). It was replaced by the JuliaSyntax port for full fidelity and
to reach the lossless tree JuliaLowering consumes. Two design decisions came out
of writing it: `2(x+1)` is a call (error), not juxtaposition; and the unified
function form needs no special-casing — it falls out of ordinary precedence.

## Next steps

Remaining stage-2 grammar deltas:

- **Item 5 — `match`** as a contextual keyword (PR JuliaLang/julia#60344 shape),
  `pattern -> result` arms. The last unstarted grammar item. Structural parse can
  be done now, but literal patterns depend on the deferred interpolation/quoting
  syntax.
- **Array rectangularity validation** (deferred from item 2): ragged literals
  (`[1,2;3]`) should be a loud parse error. Needs a tree-shape check that sibling
  groups at each dimension have consistent extents; currently ragged input parses
  to a mismatched structure.
- **Module surface syntax** (from the module-system design, not yet in the
  parser): `using M` / `using M: a, b` selective + dotted-relative paths, `module
  foo` / `part foo` declarations, removing `import`/`include`. Most of the module
  system is lowering/runtime, but these surface forms are parser-buildable.

Beyond stage 2: string interpolation/quoting (also unblocks `match` literal
patterns and the deferred macro work), retarget tooling onto the green tree,
then wire toward a **SeqJuLowering** that matches JuliaLowering *conceptually*
(not tree-identically — this gives freedom to keep pruning). Separately: `Base`
cleanup (goal #1, not started) and the macro system (adopt JuliaLowering's
hygienic/provenance "macro2").

## Reflection (does the port actually get simpler?)

Two kinds of simplicity, tracked separately: **grammar/semantic** (fewer
ambiguous cases — the project's goal #2) is clearly improving (one `=`, no
whitespace significance, one array form, no `using`/`import` split, fewer
keywords). **Parser-code** simplicity initially did *not* improve — "fail loud"
adds parse-time checks, and morphing a heavyweight port leaves dual paths. The
fix is to *prune* as each construct is seqju-ified rather than only adding: the
whitespace-insensitivity work let ~244 lines be deleted. Since SeqJuLowering need
not match JuliaLowering's tree, this pruning can continue.
