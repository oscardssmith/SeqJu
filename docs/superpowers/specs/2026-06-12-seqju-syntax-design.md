# seqju Syntax Design

**Status:** Draft — living document, updated as decisions are made.
**Date:** 2026-06-12

## Context

seqju is a successor language to Julia. Relationship to existing Julia:

- **Shared runtime and method system** (drop-in successor). seqju and Julia code
  can call each other directly — same world, same methods.
- **Name mangling** keeps seqju and Julia symbols in **separate namespaces**, so
  function/type names need not correspond across the two languages.
- Compiler internals (inference, codegen, runtime) are reused. The front end
  (parser, lowering, surface type language) is redesigned.

The front-end components in the tree are `JuliaSyntax/` (parser) and
`JuliaLowering/` (desugaring toward the compiler's IR).

### Design goals

1. **Remove cruft** — drop unnecessary `Base` features (much of which predates
   Julia's package manager).
2. **Simpler parsing, fewer ambiguous cases** — eliminate constructs where it is
   unclear what code does. Bias toward *failing loud* over silently surprising.

> Note: the *type-system* portion of this redesign is large enough to live in its
> own document — see `2026-06-12-seqju-type-system-design.md`. This document
> covers surface syntax.

## Decided items

### 0. Blocks

`begin … end` is the **sole** multi-statement block form. A block evaluates to
its last expression.

Parens are **not** a block form: `( … )` is reserved for grouping, tuples, and
named tuples (see item 5). This removes the `(; a, b)`-named-tuple vs
`(a; b)`-block ambiguity entirely — `;` inside parens has exactly one meaning (a
named section follows, item 5), never "statement separator."

> Revises an earlier draft in which `begin…end` and `( … ; … )` were synonyms.
> The parens-as-block sugar was dropped because it was the source of the
> named-tuple/block overload. Cost: the inline-block idiom
> `x = (tmp = f(); tmp + 1)` becomes `x = begin tmp = f(); tmp + 1 end`.

### 1. Function definitions (unified)

Julia's four-ish function forms (`function f(x) … end`, short `f(x) = …`,
anonymous `x -> …`, anonymous-long `function (x) … end`, plus `do`) collapse into
**one grammar**: a function literal is `(params) -> body`; prepending a name makes
it a named, dispatchable method definition.

```
add(a::Int, b)::Float64 -> a + b     # named method definition
(a, b) -> a + b                      # anonymous — same grammar, name omitted
```

- A named definition associates the name with a function literal; because the
  name is a generic function, **repeating it with a new signature adds a method**
  (Julia semantics, unchanged).
- **`->` is the body separator** in both named and anonymous forms. This removes
  the named/anonymous semantic mismatch and frees `=`.
- **`=` becomes assignment-only.** `function … end` long form is **removed**;
  multi-statement bodies use a `begin … end` block (item 0):
  `add(a, b) -> begin t = a + b; t * 2 end`.
- **Parens around params are always required**, including single-arg anonymous
  (`(x) -> x+1`, never `x -> x+1`). This removes the `x, y -> y, 1` ambiguity
  (one param or two? body `y` or `y, 1`?).
- **Return type:** optional `::RetType` after the param list:
  `add(a, b)::Float64 -> …`.
- **Parameter annotations** use `::` (`a::Int`). Single `:` is *not* used as a
  declaration marker.
- **`do` blocks removed** for now — we want to see whether trailing closures (or
  another mechanism) make them unnecessary.

Parsing: `name(params) ->` is a definition; `name(params)` without a trailing
`->` is a call. The `->` is the disambiguator (modest lookahead).

### 2. Array literals

`Array` has **FixedSizeArrays.jl semantics**: dense, fixed shape/rank, in-place
element mutation, **no resize**. The growable container is a separate type,
`List`. (This splits Julia's overloaded `Vector`, which does double duty as both
the dense math object and the growable list.)

- **`[…]` builds an `Array`.**
- **Entries are elements.** A literal describes shape + elements only; there is
  **no value-dependent concatenation** (Julia's `hvncat` behavior where `[A B]`
  concatenates if `A`/`B` are matrices but collects if scalars). `[[1,2],[3,4]]`
  is a genuine `Array` of `Array`s. Block/concatenation construction moves to an
  explicit constructor (name TBD, e.g. `blockcat`).
- **Delimiters** express shape, no whitespace-significance:
  - comma → across (dimension 2)
  - one `;` → down (dimension 1)
  - `;;` → dimension 3, `;;;` → dimension 4, …

  ```
  [1, 2, 3]            # 1-D, shape (3,)
  [1, 2; 3, 4]         # 2-D, shape (2,2); reads as written: rows (1,2) and (3,4)
  [1, 2 ;; 3, 4]       # 3-D break along dim 3
  ```

  Reads visually as written; **column-major preserved** (matches the shared
  memory layout / runtime — row-major would break interop for no syntactic gain).
- **Element type** of a literal:
  - Bare literal infers via promotion: `[1, 2, 3]` → `Array{Int}`.
  - Type-prefixed asserts/converts: `Float64[1, 2, 3]`.
  - **Empty arrays must be prefixed**: `Int[]`.
- **`List`** is constructed from an array literal: `List([1, 2, 3])`.

### 3. Juxtaposition multiplication

Kept for a numeric literal immediately followed by an **identifier** (`2x` ≡
`2*x`, `2π`, `3im`), **except a juxtaposed product may not be the *divisor*
without parentheses** — the only case where "juxtaposition binds tighter"
disagrees with left-to-right reading.

A numeric literal immediately followed by `(` is **not** juxtaposition — `2(x+1)`
is a **call** of `2`, which is an error (statically detectable: the callee is a
literal number). This keeps `expr(...)` *uniformly* a call and removes the
"is `a(b)` a call or a multiply?" ambiguity. Write `2*(x+1)`.

- `1/2x` → **error** (juxtaposition immediately after `/`). Write `1/(2x)` or
  `(1/2)x`.
- `2x\3` → **error** (juxtaposition immediately before `\`; `\` is left-division,
  so its denominator is the left operand).
- `2x/3` → ok (`(2*x)/3` == left-to-right reading).
- `2\3x` → ok (numerator-side juxtaposition).
- `//` behaves exactly like `/`.
- `^` is unaffected (`2x^2` = `2*(x^2)` stays valid).
- `*`, `+`, `-` adjacency is always fine.

### 4. `where` / type parameters

`where` is **kept** (for both method definitions and type expressions), postfix
as in current Julia, but **regularized** to remove its warts:

- **Braces mandatory**: always `where {T}`, never `where T`.
- **No stacking**: exactly one `where {…}` clause per definition; no
  `… where T where S`.
- The assignment-ambiguity parse trap (cf. Julia commit `d569d072`, "Fix
  assignment to `where` creating unintentional functions") is **forbidden** at the
  grammar level.

```
setindex!(A::Vector{T}, x::T, i::Integer) where {T} -> ...
x::(Vector{T} where {T <: Real})
```

The leading-brace form `f{T<:Bound}(…)` (Julia 0.5 style) was considered and
rejected — it was deliberately removed in Julia 0.6 and was not well-liked
(name clutter, looked like a parametric call, call-site ambiguity).

This accepts the type/function **param-declaration asymmetry** (structs declare
parameters with a leading `{T}`; functions constrain with a trailing `where`) —
the current Julia state, which users live with comfortably because defining a
type and constraining a method feel like different acts.

### 5. Semicolon (`;`)

`;` has a small, fixed set of meanings, each unambiguous in its bracket context:

- **Array dimension separator** inside `[…]` — `;` = dim 1, `;;` = dim 3, … (item 2).
- **Statement separator** inside `begin … end` (item 0).
- **"Named section follows"** inside `( … )` and call argument lists — **one
  consistent meaning** across calls, definitions, tuples, and named tuples:
  - `f(a, b; c=1, d=2)` — call: positional then keyword args (kwarg separator kept).
  - `f(a, b; c=1) -> …` — definition: same.
  - `(x, y; a=1)` — tuple with a named section.
  - `(; a, b)` — all-named (named tuple).

Parens are **never** a block (item 0), so `;` inside `()` is *only ever* the
named-section marker — never a statement separator. This eliminates Julia's
position-dependent `(; a, b)`-vs-`(a; b)` trap.

REPL-only behaviors (trailing `;` suppresses output; leading `;` enters shell
mode) are kept untouched; they are not language syntax.

> Named-tuple *literal* syntax (`(a = 1, b = 2)`, `(; a, b)`) and the broader
> tuple-vs-grouping-parens design are tracked under open items.

### 6. Destructuring / splatting arity

Destructuring binds positionally and requires **exact arity**. A length mismatch
in **either** direction is an error — fixing Julia's asymmetry where too few
elements errors but too many are silently dropped:

```
a, b = (1, 2, 3)     # ERROR (too many) — Julia silently drops the 3
a, b, c = (1, 2)     # ERROR (too few)
```

To consume extras you must be explicit:

- **`_`** — a placeholder slot that binds nothing but still counts toward arity:
  `a, b, _ = (1, 2, 3)` (exactly three, third discarded).
- **`...` slurp** — collects a sub-sequence into a binding (or `_...` to discard
  the tail). **Allowed mid-pattern**, not just last:

  ```
  a, xs..., b = xs        # a = first, b = last, xs = middle
  a, b, _... = (1,2,3,4)  # discard the rest
  ```

Scope: this exact-arity rule applies to **destructuring / assignment only**.
Function-call splatting (`f(xs...)`) is unchanged — call-site arity is already
checked by dispatch, and a missing method is a clear error.

### 7. Tuples and named tuples (paren literals)

With parens no longer a block form (item 0) and `;` meaning "named section
follows" (item 5), `( … )` literals are fully pinned:

- **Grouping:** `(x)` is just the value `x`.
- **Tuple:** a comma makes a tuple. `(x, y)`, and the **1-tuple is `(x,)`**
  (trailing comma kept — unambiguous, and consistent with "`,` makes a tuple").
- **Empty tuple:** `()`.
- **Named tuple:** `(a = 1, b = 2)`. The all-named form may lead with `;`:
  `(; a, b)`.
- **Named-tuple shorthand kept:** `(; a, b)` means `(a = a, b = b)` (pull from
  variables of the same name). Consequently `(x; y)` is a tuple with positional
  `x` and named `y` bound from variable `y`, i.e. `(x, y = y)`.

### 8. Adjoint `'` and char literals

The `'` glyph keeps both of its meanings, disambiguated lexically:

- **Postfix adjoint operator** — `A'`, `x'`, `a''`. Required to be **space-tight**:
  the postfix `'` may take **no leading whitespace** (`a'` legal; `a '` is not a
  postfix adjoint). This makes the rule crisp.
- **Char-literal delimiter** — `'a'`, `'\n'`, `'\''`.

Disambiguation rule: after a token that ends a value (identifier, `)`, `]`,
number, or another `'`) with no intervening space, `'` is the **postfix
adjoint**; otherwise it **opens a char literal**.

```
a'           # adjoint of a
f('a')       # char literal
[a' b]       # a-adjoint, then b
x = 'a'      # char literal
```

This keeps the heavily-used `A'` numerical notation and the standard `'a'` char
syntax, at the cost of one clearly-specified lexer special case. (Note: Julia's
`.'` non-conjugating transpose was removed in 0.7 over parsing trouble; seqju does
not reintroduce it — use a `transpose` function.)

### 9. `end` / `begin` in indexing

Inside `A[…]`, `begin` = first index and `end` = last index, kept for their
ergonomics (`A[end]`, `A[2:end]`, `A[begin:end]`).

To remove the collision with `begin…end` blocks (item 0): **`begin…end` blocks are
not permitted as index expressions.** Inside `[…]`, `begin`/`end` are
*unconditionally* the first/last-index markers — there is no block interpretation
in index position. If you need a computed index, bind it to a variable first.

`end`/`begin` refer to the **innermost enclosing `[…]`**'s array, so nested
indexing like `A[g(B[end])]` resolves `end` against `B`. This requires the
context-tracking lowering pass (cf. Julia's `replace_ref_end!`), which seqju
inherits; the rule is well-defined.

The `...`-as-boundary-sentinel alternative (`2:...`, `...:5`, NumPy-style
`A[..., j]`) was considered and rejected: it would free `begin`/`end` to be
block-only, but at the cost of a third context-distinguished meaning for `...`
(alongside splat and slurp) and an overlap with index-splatting `A[v...]`.

### 10. Trailing closures (the `do` replacement)

**No trailing-closure syntax.** A bare trailing closure (Swift/Kotlin style)
would collide directly with the function-definition grammar of item 1:
`call(args) (cparams) -> body` is indistinguishable from defining a method on
`call(args)` (both are `‹callish›(params) -> body`). So we add no such sugar.

Instead, `do` is replaced by **library design**: partial-application combinators
make the closure-last pattern ergonomic, so the motivating APIs are reshaped to be
curried with the closure as the final call's argument.

```
Fix2{open}("f.txt")(io -> begin … end)
```

`Fix2{open}` fixes `open`'s second argument (the filename); applying it to
`"f.txt"` yields a function awaiting the closure, which the final `(…)` supplies.
The closure is the last call's argument (fixing `do`'s closure-*first* oddity),
and the whole thing is a pure **expression** (type application → construct →
call), so it does *not* trip the method-definition ambiguity.

- `Fix2` (spelling may change during base cleanup) is the idiom that **replaces
  the need for `do`**, and belongs in the prelude as a first-class combinator
  (alongside its siblings / a general curry).
- This relies on **functions being usable as type parameters** (`Fix2{open}`).
  Functions are singletons, so their types parameterize cleanly — and this
  capability is a baseline requirement of any type system seqju would adopt, not
  a special accommodation.

### 11. Comprehensions

Comprehensions produce `Array`s, coherently with item 2.

- **Two multi-iterator forms, with a crisp shape rule:**
  - **Comma-separated iterators** → rectangular **N-D** product; *N iterators ⇒ N
    dimensions* (matches item 2's delimiter rule). Iterators are independent.
    `[x*y for x in 1:2, y in 1:3]` → a 2×3 `Array`.
  - **Repeated `for`** → **flattened 1-D**; later iterators may depend on earlier
    ones (jagged/dependent iteration). `[x*y for x in 1:2 for y in 1:3]` → a
    6-element 1-D `Array`; `[f(x,y) for x in 1:3 for y in 1:x]` is valid.
- **Iteration keyword: `in` only.** Julia's `=` and `∈` spellings are dropped
  (`=` is confusing against assignment). Whether `∈` returns as a unicode alias is
  deferred to a separate "unicode operator aliases" policy.
- **Filtering:** `if cond` clauses kept.
- **Forms and typing:**
  - `[… for …]` → eager `Array`.
  - `(… for …)` → lazy **generator**.
  - `Int[… for …]` → asserted element type (item 2 type-prefix).
  - Dict/Set comprehensions ride on constructor + generator
    (`Dict(k => v for …)`), consistent with the Set/Dict-literal punt.

> Desugars onto the iteration protocol (item 14).

### 12. Sum types (`Union` + `match`) and pattern matching

seqju adds **no new sum-type / ADT / `enum` type**. The existing type system
already expresses sum types; the only new thing is an ergonomic way to *consume*
them — `match`. (This is a surface/library matter, not a type-system change, which
is why it lives here.)

Sum types are expressed with pre-existing features:

- **Closed sums = `Union{…}`** — members known. Built from ordinary struct
  definitions + a `Union` alias:
  - `Option{T} = Union{Some{T}, Nothing}` — reuses Julia's `Some(x)` / `nothing`
    spelling (interop preserved; `Some(nothing)` is a *present* `nothing`).
  - `Result{T, E} = Union{Ok{T}, Err{E}}`.
  - `IterStep{V, S} = Union{Yield{V, S}, Done}`, parser nodes, etc.
- **Open sums = abstract type + concrete subtypes** — members extensible.

A lightweight `enum`/sum-type *declaration sugar* (defining the structs + `Union`
alias in one form) may be added later as pure surface convenience; it is not a new
type-system feature.

**`match`** does the ergonomic destructuring/dispatch, closely following Julia PR
`JuliaLang/julia#60344`:

```
match x
    ::Float64    -> 20
    x::String    -> sizeof(x)
    Yield(v, s)  -> use(v)
    _            -> 8
end
```

- **Arm syntax is `pattern -> result`** — the *same* `->` as function bodies
  (item 1). Consistent.
- **`match` is a contextual keyword** (keyword only before whitespace + an
  expression), so it does not steal the identifier.
- **Pattern forms:** type (`::T`), type + binding (`x::T`), sum-type variant
  destructuring (`Yield(v, s)`), tuple/property destructuring, literal patterns,
  variable bindings, guards, and the **`_` wildcard** — the *same* `_` as the
  destructuring discard slot (item 6). One meaning of `_` language-wide.
- **Exhaustiveness — seqju diverges from the PR here:**
  - Matching a **closed sum type** → **static exhaustiveness checking** (a missing
    variant is a *compile error*). This is a primary payoff of ADTs.
  - Matching **open/abstract types** → runtime-error on fall-through (PR
    behavior), since the case set isn't closed.
- Desugars to a matcher / nested-conditional chain (per the PR), not a jump table.

> Literal patterns use an interpolation-style form (`$(expr)` in the PR); the exact
> quoting/interpolation syntax depends on the deferred macro/quoting decisions.

### 13. `yield` generators

User-level iteration is written with **Pythonic `yield` generators**, compiled as
**sugar** — a **stackless state-machine transform** in lowering, *not* a
coroutine/async runtime:

- `yield` must appear **lexically** in the generator body (you cannot `yield` from
  an arbitrary callee). This lets lowering compile the function into a struct
  holding suspended state + a `next` method that resumes at the right `yield`
  point — the Python/C#/Rust `gen` model. No tasks, no scheduler, no stack
  copying.
- Generators lower onto the iteration protocol (item 14).

### 14. Iteration protocol

The iteration protocol returns an **`Option`** of (value, next-state):

```
next(itr, state) -> Option{Tuple{V, S}}
```

This reuses `Option` (`Some` / `nothing`, item 12) for maximal interop — it is
Julia's `iterate` with an explicit option type rather than a bare
`Union{Nothing, Tuple}` sentinel. External, state-threading model, as today.

- `for` loops and comprehensions (item 11) desugar onto this.
- `yield` generators (item 13) compile to a state-machine struct implementing
  `next`.
- **Open question:** whether a separate **lending** protocol variant (yielding a
  view/reference valid only until the next step) is worth a dedicated `IterStep`
  sum type instead of `Option{Tuple{V,S}}`. Relevant given the `Array`/`List`
  split and FixedSizeArrays (in-place views over storage). Deferred.

### 15. Binding introduction (`:=`) vs assignment (`=`)

To catch the Julia gripe where a typo'd assignment silently creates a new
variable — and to dissolve soft/hard scope ambiguity — introduction and
assignment are distinct:

- **`:=` introduces** a new binding in the enclosing real scope.
- **`=` assigns** an existing binding (found by lexical lookup outward). Assigning
  a name that is not bound is a **runtime error** — so `xx = 2` (typo for `x`) is
  caught. Augmented assignment (`+=`, …) is `=`-style (requires an existing
  binding).

  The unbound-assignment check is a **runtime** error (not compile-time) on
  purpose: at global/REPL scope, whether a name is bound is a runtime property
  (defined earlier in the session, in an included file, or another module), so it
  cannot be decided statically there. A single runtime rule across global and
  local scope is what **lets the soft-scope ruleset be removed entirely** without
  compile-time global-binding analysis. (The compiler may still report provable
  local cases earlier as a convenience, but the defined semantics is a runtime
  error.)

This makes scope explicit and **removes the soft-scope ruleset**: `:=` always
binds *here* (shadowing any outer name); `=` always targets an existing binding.

**Scoping rules (all checked at compile time, post-macro-expansion):**

- **`if` is non-scoping** — bindings introduced in a branch live in the enclosing
  scope, not a per-branch scope.
- A `:=` binding is **usable only on paths where it is definitely assigned**;
  using a possibly-unbound name is a **compile error**.
- A binding is usable **after** a conditional iff a **complete `if`/`elseif`/`else`
  chain assigns it in every branch** (nested complete chains compose). Within the
  same branch after its `:=`, the binding is usable — so single-branch temps work:

  ```
  if c
      tmp := expensive()   # usable within this branch (definitely assigned here)
      use(tmp)
  end
  # tmp NOT usable here — not definitely assigned on the !c path
  ```

- Re-`:=` of a name already definitely-assigned on the same path → compile error.
- **Loop body is a scope** — `:=` inside a loop is fresh each iteration; accumulate
  with `:=` before the loop and `=` inside.

**`local` and `global` keywords both removed.** `local` is redundant (`:=` is the
local-introduction form), and `global` is unnecessary: `=` reaches a module global
by ordinary lexical lookup outward (erroring at runtime if unbound), so writing a
global from inside a function needs no marker.

Lexing: `:=` is a distinct token; no collision with `:` (ranges/symbols) or `::`
(annotations). (Python's walrus precedent.)

### 16. Module imports (`import` removed)

Julia exposes **two** name-bringing constructs — `using` (pull a module's
exported names into scope) and `import` (bring names in for explicit
qualification / method extension). seqju keeps **only `using`** and **removes
`import`** — two overlapping mechanisms is exactly the kind of pre-package-manager
cruft goal #1 targets, and the `using`-vs-`import` distinction is a recurring
source of confusion (which form do I need to *extend* a method vs *call* it?).

- **`using Mod`** brings `Mod`'s public names into scope (unchanged).
- **Method extension** and **qualified access** use ordinary **qualified names**
  (`Mod.f(x) -> …` to add a method to `Mod.f`; `Mod.x` to reference a name),
  which already work without `import` — so nothing expressive is lost.

> **TBD:** the precise surface for selective import (Julia's
> `using Mod: a, b` / `import Mod: a`), whether `using Mod: a` is retained as the
> one selective form, and how this interacts with the name-mangling /
> separate-namespace scheme (Context). Tracked as an open detail.

## Punted

- **Set / Dict literals (`{}`).** `{}` stays unassigned/reserved; `Set`/`Dict` are
  constructor-only for now. Revisit later. (Note the interaction with type
  application `Array{T}`, which also uses `{}`, and with element-type inference
  for empty literals — Julia infers element types from contents, so empties need
  explicit typing, unlike Python's `Dict{Any,Any}` default.)

## Open items (not yet decided)

- **Structured control flow / remove `goto`.** Drop `@goto`/`@label`, enforcing
  structured control flow. Pairs with adding **labeled `break`/`continue`** to
  recover the legitimate `goto` use cases so nothing expressive is lost.
- **Unicode operator aliases** policy (e.g. whether `∈` aliases `in`).
- **Quoting / interpolation syntax** (`$(…)` etc.) — needed by `match` literal
  patterns (item 12); tied to the deferred macro/`JuliaLowering` decisions.
- **Lending iteration variant** — see item 14 (whether a dedicated `IterStep` sum
  type is worth it for view-yielding iterators).

## Deferred (blocked)

- **Macro-call forms** (`@m x` vs `@m(x)`, string/command macro suffixes).
  Deferred until we understand `JuliaLowering/` better — macro surface syntax is
  entangled with lowering and hygiene, and those decisions should be grounded in
  how the lowering layer actually works.

  **Direction (intent, details TBD):** adopt the new macro system that
  `JuliaLowering/` introduces — hygienic macros with provenance tracking ("macro2"
  / `SyntaxTree`-based, replacing `Expr`-based `macroexpand`). This is the desired
  foundation; the exact surface syntax and what fully adopting it entails still
  need to be worked out once the lowering layer is understood.

## Related

- `2026-06-12-seqju-type-system-design.md` — type-system foundations.
