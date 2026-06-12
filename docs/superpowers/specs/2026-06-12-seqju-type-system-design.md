# seqju Type System Design

**Status:** Draft — living document, updated as decisions are made.
**Date:** 2026-06-12

## Context

seqju is a successor language to Julia. Its original framing was a *front-end
redesign* — new surface syntax over Julia's existing compiler, runtime, and type
engine, with name mangling so seqju and Julia symbols share the runtime but live
in separate namespaces (function/type names need not correspond).

While cataloguing syntax decisions we reached the conclusion that the **type
system itself** needs a different *interface* than Julia's. This is the decision
that makes seqju a genuinely separate language rather than a re-parsed Julia.

The motivation, drawn from conversations with expert Julia users: Julia's type
system is, in effect, an accidental *query language*. Existential `where`,
covariant tuples, diagonal type variables, and `Union`/`UnionAll` nesting compose
into a space of subtype queries that is at the edge of decidability, that no one
fully understands (the diagonal rule being exhibit A), and that is far larger
than the set of queries any real program intends to ask. The pathologies live in
the *interactions* between individually-reasonable features.

## Architectural principle

> **seqju's type system is a restricted, legible *subset* of Julia's.**
> Every seqju type maps to a Julia type, so the shared runtime, dispatch, and
> `jl_subtype` engine are reused unchanged (plus a few minor additions for
> interop). The restriction lives at the **surface**: seqju does not let you
> *write* the pathological queries, even though the underlying engine could still
> represent them. Comprehensibility comes from the front end refusing to express
> the confusing cases — not from changing the engine.

Design approach: **top-down / use-cases-up.** We start from Julia's system and
restrict the surface to exactly the queries real dispatch and constraints need,
rather than re-deriving the mess by composing features. Interop is preserved
because the restricted surface still lowers onto the existing engine.

## Decisions

### 1. Type variables capture the type at their binding site

A bound type variable denotes the type *at the position where it is bound*:

- Bound to a **whole value** (`x::T`) → `T` is that value's **concrete** type.
- Bound **inside a parametric type** (`A::Vector{T}`) → `T` is that container's
  type *parameter*, which **may be abstract** (e.g. `Vector{Real}` binds
  `T = Real`).
- Used in several **whole-value** positions → all must be the **same concrete
  type**.

This single sentence is the whole rule. It kills Julia's abstract-widening
surprise (where `f(x::T, y::T)` with `f(1, 2.0)` silently does *not* match
because `T` won't widen to `Real`), while keeping fundamental patterns like:

```
setindex!(A::Vector{T}, x::T, i::Integer) where {T} -> ...
```

correct: for a `Vector{Real}`, `T = Real` (container-pinned, abstract allowed),
and `x::Real` accepts any `Real`.

Abstract types remain valid as **dispatch annotations** (`f(x::Number)`) and as
**container parameters** (`Vector{Real}`). Legibility comes from the binding-site
rule, not from banning abstractness.

### 2. The diagonal rule is kept, but confined and made legible

The diagonal rule is *load-bearing*: it is precisely the mechanism that lets
`f(x::T, y::T)` mean "same concrete type" while
`setindex!(A::Vector{T}, x::T, …)` lets `T` be the container's (possibly
abstract) element type. The difference is covariant (whole-value) vs invariant
(inside-a-container) position.

The problem in Julia was never that the rule is *wrong* — it is that the behavior
is **inferred silently from variance position**, which is invisible. seqju keeps
the rule but:

- States it as the single binding-site sentence in §1.
- **Confines it to the signature domain** (see §4), so it never leaks into how
  ordinary data values subtype.

### 3. Data tuples are invariant

`Tuple{Int, Int}` is **not** a subtype of `Tuple{Real, Real}`. Data tuples behave
like every other parametric data type — invariant — removing covariance (and the
associated subtyping complexity) from ordinary value code.

**Embedding:** seqju data tuples lower to an *invariant* representation — a
parametric immutable struct wrapping a native Julia tuple. Structs are invariant
in Julia, so seqju tuple values get invariant subtyping for free without touching
the engine.

### 4. Method signatures are a distinct construct, not data-tuple types

In Julia, a method signature *is* a `Tuple` type, so tuple covariance and dispatch
covariance are forced to be the same mechanism. seqju splits them:

- **Signatures** are their own construct, carrying covariant argument-matching and
  the diagonal rule. That behavior is confined here, in the dispatch domain.
- **Data tuples** are the invariant value type of §3.

**Embedding:** signatures still lower to Julia's native (covariant) `Tuple` types
— exactly what Julia's method table wants — so dispatch reuses the engine
unchanged. Native `Tuple` thus becomes an *internal/interop* type used for
signatures; seqju's surface `Tuple` is the invariant data type. The two stop
being the same thing.

### 5. Functions are usable as type parameters

Functions are singletons, so their *types* can parameterize other types — e.g.
`Fix2{open}` (used in the syntax spec's `do`-replacement idiom). This is treated
as a **baseline requirement** of any type system seqju adopts, not a special
accommodation. It is already expressible on the shared engine (each function has a
singleton type).

> **Note:** Sum types (`Union` + `match`) and the iteration protocol were
> considered here but are **not** type-system changes — they reuse existing
> features (`Union`, structs, abstract hierarchies) and add only surface/library
> constructs (`match`, `next`). They are documented in the syntax spec
> (items 12 and 14). The only type-system-relevant consequence — that `match` over
> a closed `Union` is statically exhaustiveness-checked while `match` over an open
> abstract type is not — follows directly from the closed/open distinction already
> in the engine.

## Open questions

- Precise list of "minor additions for interop" to Julia's engine, if any.
- How seqju code dispatches on / constructs Julia (covariant) tuples across the
  interop boundary.
- Variance syntax surface (how, if at all, users annotate variance) — likely
  resolved by the `where` / `{<:Bound}` syntax decisions in the syntax spec.

## Related

- See `2026-06-12-seqju-syntax-design.md` for the surface-syntax decisions,
  including `where` (regularized) and type-parameter syntax.
