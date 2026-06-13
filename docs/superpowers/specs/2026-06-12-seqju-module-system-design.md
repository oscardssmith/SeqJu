# seqju Module System Design

**Status:** Draft — living document, updated as decisions are made.
**Date:** 2026-06-12

## Context

seqju shares Julia's runtime, dispatch engine, and `Module` machinery, with name
mangling keeping seqju and Julia symbols in separate namespaces (see the syntax
and type-system design docs). This document covers the **surface module system**:
how names flow between modules, how methods extend across modules, how source
files compose into modules, and how all of this behaves at the REPL.

The redesign is driven by the project's two goals — remove pre-package-manager
cruft, and prefer explicit / fail-loud constructs over ambiguous ones — applied
to the part of Julia that newcomers consistently struggle with: `using`/`import`
and `include`.

### The tension this design resolves

Two use sites pull in opposite directions, and seqju serves both:

- **Scripting / REPL:** bringing in all of a package's exports is essential —
  nobody wants to spell out that `plot` comes from `Plots`.
- **Large maintainable codebases:** knowing where a name comes from, and that a
  definition doesn't silently clobber an imported one, is what keeps the code
  legible.

The resolution: wildcard bring-in stays available *and is made safe* (no silent
shadowing, no silent conflicts), while selective imports and qualified access
give source-local origin where it matters.

### Heritage: the CL branch vs the Racket branch

Julia's module model descends from **Common Lisp packages**: a *symbol*
namespace **decoupled from files** (a package spans many files; `in-package`
switches namespace), with `use-package` as the wildcard import (conflicts
resolved by `shadow`), and load **ordering pushed into a build layer** (ASDF's
dependency DAG — Julia's `Project.toml`/Pkg is its descendant). Live redefinition
of functions, methods, and classes (with instance migration) is the CL image
model — the heritage of Julia's interactive REPL.

**seqju deliberately steps to the Racket branch** of the same family: Racket is
essentially **file = module** (`require`/`provide`, one module per file),
order-independent module bodies, rich selective imports (`only`/`except`/
`rename`/`prefix`), and **phase separation** that cleanly orders compile-time
(macro) code against runtime code. This is the modern, principled Lisp module
design, and it aligns with seqju's move toward JuliaLowering's hygienic "macro2".
seqju keeps a controlled bridge back to the CL "one namespace, many files" model
as the explicit `part` opt-in (below).

## Name flow: `using`

**One name-flow construct, `using`.** Julia's `import` is **removed** — two
overlapping mechanisms is exactly the accreted cruft goal #1 targets, and the
`using`-vs-`import` split is a recurring source of confusion (which one do I need
to *extend* a method vs *call* it?).

- **Wildcard:** `using M` — binds `M` (for qualified access) and brings `M`'s
  **exported** names into scope. The scripting-ergonomic form.
- **Selective:** `using M: a, b` — brings `a` and `b` into scope **and** binds
  `M`. May name **non-exported** names (the export list is a soft gate, below).
- **External packages** resolve by bare name (`using OtherPkg`), via the package
  manager, as today.

> Rich selective-import specs (`rename`, `prefix`, `except`), as in R6RS/Racket,
> are a candidate extension — recorded as open, not yet specified.

### Visibility: `export` is a soft gate

A module declares its public surface with an explicit **`export`** list
(Julia-style). The list **gates only wildcard bring-in** — it controls what
`using M` pulls in. It is **not** a hard encapsulation boundary:

- Qualified `M.f` reaches **any** name in `M`, exported or not.
- Selective `using M: f` may name a non-exported `f`.

This keeps an escape hatch into internals (tests, debugging) while still giving
the wildcard form a curated default surface.

### Re-export

`using M` does **not** re-export `M`'s names from your module. To re-expose a
brought-in name, list it in your own `export`. (Avoids accidental public-surface
growth.)

## Definition and extension

This is where Julia's worst gotcha lives (after `using M`, defining `f` for an
in-scope `f` silently makes a *new* `f` rather than extending `M.f`). seqju makes
the choice explicit and loud:

- **Names you define in your module are yours.** Repeating a name with a new
  signature adds a method; with the same signature, replaces it (Julia dispatch
  semantics, unchanged — see syntax-design item 1).
- **To add a method to a *foreign* generic, qualify the definition:**
  `Plots.plot(x::MyType) -> …`. This makes cross-module extension (and the
  type-piracy risk it carries) visible at the definition site.
- **A bare definition of a name currently in scope from a `using` is a loud
  error** — e.g. after `using Plots`, a bare `plot(x) -> …` errors, directing you
  to either qualify (`Plots.plot(…) -> …`) to extend, or rename. **No silent
  shadow-vs-extend, ever.**

## Conflicts

Two wildcard `using`s may bring the same name (`using Plots; using Makie`, both
export `plot`):

- The two `using`s **coexist** — incidental overlap is harmless.
- An **unqualified reference** to the ambiguous name is a **loud error**
  (`plot` is ambiguous: `Plots.plot` or `Makie.plot`), resolved by qualifying.
- **No silent winner** — neither last-wins nor first-wins.

This is the lazy model (report at use, not at the second `using`), chosen for
scripting ergonomics: you can pull in two big packages and only pay attention to
overlap if you actually touch an overlapping name.

## Composition: file = module

Each **source file is a module**, and the module path mirrors its location under
the package source root: `src/geometry/circle.sju` → `MyPkg.geometry.circle`.
This restores the file↔module map newcomers expect (jump-to-definition works),
collapses Julia's two file-using mechanisms into one, and is idempotent and
order-insensitive — fixing the cluster of expectations Julia's textual `include`
violates.

Consequently seqju **removes**:

- the whole-file **`module … end` wrapper** (the file boundary *is* the module
  boundary), and
- **`include`** (textual, runtime, order-sensitive paste).

### Declared module tree (Rust-style)

A file joins the package tree only when a parent **declares** it. A file not
reached by any declaration is simply not part of the package.

- **`module circle`** (no body) → loads `circle.sju` as **submodule** `circle`
  (its own namespace).
- **`module circle begin … end`** → rare **inline** nested module.
- **Layout:** module `foo` lives in `foo.sju`; if it has children, they sit in a
  sibling `foo/` directory and `foo.sju` declares them. The package root file
  (`src/MyPkg.sju`) declares the top-level modules.

Declaration is a deliberate cost (you name your submodules) taken in exchange for
a legible, statically-readable module tree. Unlike Julia's `include` it is
*declarative* (not a runtime call), *creates a namespace*, is *order-insensitive*
and *idempotent*, and the build set is readable in source.

### The `part` opt-in: one flat module across files

file = module loses Julia's "one big logical module split across many files,
shared scope" idiom — the idiom most of today's Julia packages (and Base) use.
seqju preserves it as a **deliberate opt-in**, not the default:

- **`part circle`** → loads `circle.sju` into **this module's own namespace**
  (flat, shared scope), *not* as a submodule.
- Definitions across all parts of a module are **mutually visible with no
  qualification**, **order-independent** (resolved by the gather pass below), and
  governed by the **single `export` list** — no internal `using` plumbing and no
  re-export needed.

`part` is, in effect, the CL "one namespace, many files" model surviving as an
explicit choice. The default (`module`) fixes the newcomer pains; `part` recovers
the big-flat-module experience for those who ask for it.

## Addressing

Internal references use **dotted-relative** paths (Julia/Python-familiar):

- `using .circle` — a child of the current module.
- `using ..shapes` — a sibling (via the parent).
- `using MyPkg.geometry.circle` — absolute, from the package root.
- External packages: bare name (`using OtherPkg`).

## Binding model and ordering

### Definitions are order-independent (gather-first)

Within a file/module — and across all `part`s of a flat module — seqju makes a
**declaration-gathering pass** before resolving bodies, so **definitions are
order-independent**: a function may reference a function, type, or method defined
later or in another part, and mutually recursive definitions just work. This is
the Racket/Go/Rust model, and is strictly better than `include`'s sequential
eval.

### Initialization and the genuine ordering residue

Order-independence covers *names*. Code that *runs* with dependencies still needs
an order, handled separately:

- **Value initialization** (consts/globals whose values depend on each other) →
  resolved by a **dependency graph**; a cycle is an error (Go's model, ASDF's
  lineage).
- **Macros before use** → the chicken-and-egg case (you must expand a macro to
  know what its call site defines). The intended tool is **Racket-style phase
  separation** — the module system tracks compile-time (macro) vs runtime phases
  and instantiates them in order — rather than Julia's blunt "macro must be
  textually before use". This aligns with the macro2 direction and is developed
  with the macro design.
- **Top-level side-effecting code** is genuinely ordered (and discouraged at
  module scope).

### Binding laziness — extent deliberately open

seqju has **whatever binding laziness its own requirements justify, and nothing
inherited for Julia's sake.** It explicitly does **not** adopt Julia 1.12's
binding-partition machinery (added to make `const` redefinable under
old-world-age backward compatibility) — seqju has no such compat burden.

The genuine seqju needs that may require deferred resolution include: global/REPL
incremental redefinition, forward references / cross-module mutual recursion, and
the syntax-design item-15 rule that an unbound `=` is a **runtime** error (which
already makes global binding a runtime property). **Redefinition — including
redefining `struct`s and `const`s — is a required deliverable** (the REPL is the
forcing case; see below). The CL image model (redefine anything live, migrate
instances) is the permissive end of the heritage; Racket's module model is the
more restricted end; seqju lands in between.

The **exact extent** of laziness is left open on purpose — it will be settled
while implementing, against these needs, rather than designed speculatively.

## REPL semantics

The REPL is the **root module** (Julia's `Main`-equivalent) and is inherently
**sequential** (incremental, fileless). Consequences, all consistent with the
design:

- **File-loading declarations are package-authoring constructs.** `module
  circle` / `part circle` are file-relative and rarely what you want typed at a
  REPL; interactively you `using SomePkg` (package-manager resolved) or define an
  inline `module circle begin … end`.
- **Forward references work in a file/`part` but not line-by-line at the REPL** —
  there is no gather pass over interactive input, so a name must exist when the
  line that uses it is evaluated. This matches Julia today and is normal for
  gather-first languages; pasting a `begin … end` block evaluates as a unit and
  recovers it.
- **`:=` / `=` are designed for this.** `:=` introduces, `=` assigns an existing
  binding (runtime error if unbound — item 15). The "re-`:=` is a compile error"
  rule is scoped to *local* definite-assignment; at global/REPL scope re-`:=`
  (redefinition) is allowed.
- **`using`, conflicts, and qualify-to-extend all hold**, and qualify-to-extend
  is *more* valuable interactively — a bare `plot(x) -> …` after `using Plots`
  loudly catching the accidental clobber people do at the REPL.
- **Redefinition is the one thing the REPL forces**, and it lands on the open
  binding item: seqju must let you redefine functions, methods, `struct`s, and
  `const`s interactively — just not necessarily via Julia 1.12's mechanism.

## Open items

- **Extent of binding laziness** — settled during implementation against the
  needs above (REPL redefinition, forward refs, runtime unbound-`=`). Must
  deliver `struct`/`const` redefinition.
- **Macro-ordering via phases** — Racket-style phase separation as the tool for
  the macro-before-use chicken-and-egg; developed with the macro2 design.
- **Rich selective-import specs** — whether `rename` / `prefix` / `except` forms
  (R6RS/Racket) are added to `using M: …`.
- **`.sju` file extension and exact layout conventions** — the `foo.sju` +
  sibling `foo/` mapping and the submodule/`part` file-resolution rules.
- **Name-mangling interaction** — how `using` and qualified access resolve across
  the seqju↔Julia mangled-namespace boundary (a seqju `using` of a Julia module
  and vice versa); depends on the Context scheme.

## Summary of changes from Julia

| Julia | seqju |
| --- | --- |
| `using` + `import` (two mechanisms) | `using` only |
| `using M` wildcard, silently shadowable | `using M` wildcard, **loud** on shadow/extend/conflict |
| extend imported `f` by `import`-ing it | extend a foreign generic by **qualifying the definition** (`M.f(…) -> …`) |
| `module … end` wrapper per package | none — **file = module** |
| `include("f.jl")` (runtime, textual, ordered) | **`module foo`** (submodule) / **`part foo`** (flat), declarative, order-independent |
| file ≠ module (CL package model) | **file = module** (Racket branch); `part` is the explicit bridge to flat multi-file |
| sequential top-level eval | **gather-first**, order-independent definitions; dependency-graph init |
| Julia 1.12 binding partitions for redefinable const | not adopted; seqju-driven binding laziness, extent open |

## Related

- `2026-06-12-seqju-syntax-design.md` — surface syntax (item 1 functions, item 15
  `:=`/`=` and scope, item 16 pointer to this doc).
- `2026-06-12-seqju-type-system-design.md` — type-system foundations and the
  name-mangling / shared-runtime context.
