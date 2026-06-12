# A recursive-descent + precedence-climbing parser for seqju.
#
# Prototype stage: emits a direct AST (`SyntaxNode`) rather than the lossless
# green tree, to validate the grammar quickly. We retarget onto the green tree
# when wiring into lowering.

"""
    SyntaxNode

A parsed syntax-tree node: a `Kind`, child nodes (empty for leaves), and the
inclusive source span `[first_byte, last_byte]`.
"""
struct SyntaxNode
    kind::Kind
    children::Vector{SyntaxNode}
    first_byte::Int
    last_byte::Int
    leaf::Bool
end

kind(n::SyntaxNode) = n.kind
is_leaf(n::SyntaxNode) = n.leaf

# A significant (non-trivia) token, annotated with whether whitespace / a
# newline immediately precedes it (needed for juxtaposition and statementing).
struct PToken
    kind::Kind
    first_byte::Int
    last_byte::Int
    space_before::Bool
    newline_before::Bool
end

function _significant_tokens(str::AbstractString)
    out = PToken[]
    space = true
    newline = false
    for t in tokenize(str)
        k = kind(t)
        if k == K"Whitespace" || k == K"Comment"
            space = true
        elseif k == K"NewlineWs"
            space = true; newline = true
        elseif k == K"EndMarker"
            push!(out, PToken(k, t.first_byte, t.last_byte, space, newline))
        else
            push!(out, PToken(k, t.first_byte, t.last_byte, space, newline))
            space = false; newline = false
        end
    end
    return out
end

mutable struct ParseState
    toks::Vector{PToken}
    str::String
    pos::Int
    paren_depth::Int   # >0 inside (), [], {} — newlines don't terminate there
end
ParseState(str::AbstractString) = ParseState(_significant_tokens(str), String(str), 1, 0)

toktext(ps::ParseState, t::PToken) =
    t.last_byte < t.first_byte ? "" : String(SubString(ps.str, t.first_byte, t.last_byte))

cur(ps::ParseState) = ps.toks[ps.pos]
curkind(ps::ParseState) = ps.toks[ps.pos].kind
function nextkind(ps::ParseState)
    ps.pos < length(ps.toks) ? ps.toks[ps.pos + 1].kind : K"EndMarker"
end
advance!(ps::ParseState) = (t = ps.toks[ps.pos]; ps.pos += 1; t)

# Build a leaf node from the current token and advance.
function leaf!(ps::ParseState)
    t = advance!(ps)
    SyntaxNode(t.kind, SyntaxNode[], t.first_byte, t.last_byte, true)
end

# Internal node spanning its children.
function node(k::Kind, children::Vector{SyntaxNode})
    f = isempty(children) ? 0 : minimum(c.first_byte for c in children)
    l = isempty(children) ? -1 : maximum(c.last_byte for c in children)
    SyntaxNode(k, children, f, l, false)
end
node(k::Kind, cs::SyntaxNode...) = node(k, collect(SyntaxNode, cs))

#-------------------------------------------------------------------------------
# Precedence table. Higher binds tighter. `right` marks right-associativity.

struct Prec
    bp::Int
    right::Bool
end

const JUXTAPOSE_BP = 45

function _infix_prec(k::Kind)
    is_prec_assignment(k)           && return Prec(10, true)   # = := op=
    k == K"=>"                      && return Prec(12, true)
    k == K"->"                      && return Prec(14, true)   # function literal
    is_prec_comparison(k) || k in KSet"isa in" && return Prec(20, false)
    k == K":"                       && return Prec(26, false)
    k == K"::"                      && return Prec(50, false)   # type annotation
    k in KSet"+ -"                  && return Prec(30, false)
    (k in KSet"* / // %" || k == Kind("\\")) && return Prec(40, false)
    k == K"^"                       && return Prec(60, true)
    return Prec(0, false)           # not an infix operator
end

#-------------------------------------------------------------------------------

"""
    parsestmt(str) -> SyntaxNode

Parse a single statement / expression.
"""
parsestmt(str::AbstractString) = parse_expr(ParseState(str), 0)

# Pratt-style expression parser.
function parse_expr(ps::ParseState, min_bp::Int)
    lhs = parse_unary(ps)
    while true
        # A newline at the top level (outside brackets) terminates the statement.
        ps.paren_depth == 0 && cur(ps).newline_before && break
        k = curkind(ps)
        p = _infix_prec(k)
        p.bp == 0 && break
        p.bp < min_bp && break
        advance!(ps)                       # consume operator
        rbp = p.right ? p.bp : p.bp + 1
        rhs = parse_expr(ps, rbp)
        lhs = _make_infix(k, lhs, rhs)
    end
    return lhs
end

# Build an infix node, applying the juxtaposition-as-divisor rule (item 3).
function _make_infix(k::Kind, lhs::SyntaxNode, rhs::SyntaxNode)
    if k == K"->"
        return node(K"function", lhs, rhs)
    elseif k == K"/" || k == K"//"
        # divisor (rhs) may not be a juxtaposition
        if rhs.kind == K"juxtapose"
            rhs = node(K"ErrorJuxtaposedDivisor", rhs)
        end
    elseif k == Kind("\\")
        # left-division: the divisor is the LEFT operand
        if lhs.kind == K"juxtapose"
            lhs = node(K"ErrorJuxtaposedDivisor", lhs)
        end
    end
    return node(k, lhs, rhs)
end

# Prefix (unary) operators.
function parse_unary(ps::ParseState)
    k = curkind(ps)
    if k in KSet"- +"
        advance!(ps)
        operand = parse_unary(ps)
        return node(k, operand)
    elseif k == K"::"
        # prefix type annotation, e.g. a `::T` match pattern
        advance!(ps)
        operand = parse_postfix(ps)
        return node(K"::", operand)
    end
    return parse_postfix(ps)
end

# A primary followed by any postfix operators (call, index, curly, field,
# adjoint) and numeric juxtaposition.
function parse_postfix(ps::ParseState)
    x = parse_primary(ps)
    while true
        k = curkind(ps)
        t = cur(ps)
        if k == K"(" && !t.space_before
            x = parse_call(ps, x)
        elseif k == K"[" && !t.space_before
            x = parse_ref(ps, x)
        elseif k == K"{" && !t.space_before
            x = parse_curly(ps, x)
        elseif k == K"."
            advance!(ps)
            field = parse_primary(ps)
            x = node(K".", x, field)
        elseif k == K"'" && !t.space_before
            advance!(ps)
            x = node(K"'", x)
        elseif _starts_juxtaposition(x, ps)
            factor = parse_postfix(ps)
            x = node(K"juxtapose", x, factor)
        else
            break
        end
    end
    return x
end

# Numeric juxtaposition: a number literal immediately followed (no space) by an
# identifier (e.g. `2x`, `2π`). A number followed by `(` is a *call* (which
# errors for a literal callee), not juxtaposition — keeping `expr(...)` uniformly
# a call.
function _starts_juxtaposition(x::SyntaxNode, ps::ParseState)
    is_number(x.kind) || return false
    t = cur(ps)
    t.space_before && return false
    return t.kind == K"Identifier"
end

function parse_call(ps::ParseState, callee::SyntaxNode)
    advance!(ps); ps.paren_depth += 1      # (
    args = SyntaxNode[callee]
    _parse_comma_list!(ps, args, K")")
    ps.paren_depth -= 1; advance!(ps)      # )
    return node(K"call", args)
end

function parse_ref(ps::ParseState, obj::SyntaxNode)
    advance!(ps); ps.paren_depth += 1      # [
    elts = SyntaxNode[obj]
    _parse_comma_list!(ps, elts, K"]")
    ps.paren_depth -= 1; advance!(ps)      # ]
    return node(K"ref", elts)
end

function parse_curly(ps::ParseState, obj::SyntaxNode)
    advance!(ps); ps.paren_depth += 1      # {
    elts = SyntaxNode[obj]
    _parse_comma_list!(ps, elts, K"}")
    ps.paren_depth -= 1; advance!(ps)      # }
    return node(K"curly", elts)
end

# Parse comma-separated expressions into `out` until `closer` (not consumed).
function _parse_comma_list!(ps::ParseState, out::Vector{SyntaxNode}, closer::Kind)
    curkind(ps) == closer && return
    while true
        push!(out, parse_expr(ps, 0))
        if curkind(ps) == K","
            advance!(ps)
            curkind(ps) == closer && break   # trailing comma
        else
            break
        end
    end
end

function parse_primary(ps::ParseState)
    k = curkind(ps)
    if k == K"Identifier" && toktext(ps, cur(ps)) == "match" && _match_heads_expr(ps)
        return parse_match(ps)
    elseif k in KSet"Integer Float Float32 String Char true false Identifier"
        return leaf!(ps)
    elseif k == K"("
        return parse_paren(ps)
    elseif k == K"["
        return parse_array(ps)
    elseif k == K"begin"
        return parse_block(ps)
    else
        # Unknown / unsupported start: consume as an error leaf to avoid loops.
        t = advance!(ps)
        return SyntaxNode(K"error", SyntaxNode[], t.first_byte, t.last_byte, true)
    end
end

# `( … )` — grouping (unwraps), tuple (with commas), or empty tuple.
function parse_paren(ps::ParseState)
    advance!(ps); ps.paren_depth += 1      # (
    if curkind(ps) == K")"
        ps.paren_depth -= 1; advance!(ps)
        return node(K"tuple", SyntaxNode[])
    end
    first = parse_expr(ps, 0)
    if curkind(ps) == K","
        elts = SyntaxNode[first]
        while curkind(ps) == K","
            advance!(ps)
            curkind(ps) == K")" && break   # trailing comma
            push!(elts, parse_expr(ps, 0))
        end
        ps.paren_depth -= 1; advance!(ps)  # )
        return node(K"tuple", elts)
    else
        ps.paren_depth -= 1; advance!(ps)  # )  — grouping, unwrap
        return first
    end
end

# `[ … ]` array literal. Elements separated by `,` (level 0) and runs of `;`
# (level = run length). A single separator level is 1-D (vect); mixing levels
# is N-D (ncat of rows). See syntax spec item 2.
function parse_array(ps::ParseState)
    advance!(ps); ps.paren_depth += 1      # [
    items = SyntaxNode[]
    seps = Int[]                           # separator level between items[i], items[i+1]
    if curkind(ps) != K"]"
        push!(items, parse_expr(ps, 0))
        while true
            k = curkind(ps)
            if k == K","
                advance!(ps); lvl = 0
            elseif k == K";"
                lvl = 0
                while curkind(ps) == K";"; advance!(ps); lvl += 1; end
            else
                break
            end
            curkind(ps) == K"]" && break   # trailing separator
            push!(seps, lvl)
            push!(items, parse_expr(ps, 0))
        end
    end
    ps.paren_depth -= 1
    curkind(ps) == K"]" && advance!(ps)
    return _build_array(items, seps)
end

function _build_array(items::Vector{SyntaxNode}, seps::Vector{Int})
    length(items) <= 1 && return node(K"vect", items)
    length(unique(seps)) <= 1 && return node(K"vect", items)   # one level -> 1-D
    return _ncat(items, seps)
end

function _ncat(items::Vector{SyntaxNode}, seps::Vector{Int})
    maxlvl = maximum(seps)
    rows = SyntaxNode[]
    for (gi, gs) in _split_groups(items, seps, maxlvl)
        push!(rows, _row(gi, gs))
    end
    return node(K"ncat", rows)
end

function _row(items::Vector{SyntaxNode}, seps::Vector{Int})
    length(items) == 1 && return items[1]
    length(unique(seps)) <= 1 && return node(K"row", items)
    return _ncat(items, seps)              # nested higher dimensions
end

# Split items into groups at separators of level `lvl`; each group carries its
# own lower-level separators.
function _split_groups(items::Vector{SyntaxNode}, seps::Vector{Int}, lvl::Int)
    groups = Tuple{Vector{SyntaxNode},Vector{Int}}[]
    cur_items = SyntaxNode[items[1]]
    cur_seps = Int[]
    for i in 1:length(seps)
        if seps[i] == lvl
            push!(groups, (cur_items, cur_seps))
            cur_items = SyntaxNode[items[i+1]]
            cur_seps = Int[]
        else
            push!(cur_seps, seps[i])
            push!(cur_items, items[i+1])
        end
    end
    push!(groups, (cur_items, cur_seps))
    return groups
end

# `match` is contextual: it heads a match-expression only when followed by
# whitespace and a token that begins an expression (PR JuliaLang/julia#60344).
function _match_heads_expr(ps::ParseState)
    nk = nextkind(ps)
    ps.pos < length(ps.toks) || return false
    ps.toks[ps.pos + 1].space_before || return false
    return nk in KSet"Integer Float Float32 String Char true false Identifier ( ["
end

# `match value` <newline> (pattern -> result)... `end`
function parse_match(ps::ParseState)
    advance!(ps)                           # match
    value = parse_expr(ps, 0)              # scrutinee (newline-terminated)
    arms = SyntaxNode[value]
    while curkind(ps) ∉ KSet"end EndMarker"
        pat = parse_expr(ps, 15)           # binds tighter than -> (14): stops at ->
        curkind(ps) == K"->" && advance!(ps)
        res = parse_expr(ps, 0)
        push!(arms, node(K"arm", pat, res))
    end
    curkind(ps) == K"end" && advance!(ps)
    return node(K"match", arms)
end

# `begin … end` block.
function parse_block(ps::ParseState)
    advance!(ps)                           # begin
    stmts = SyntaxNode[]
    while curkind(ps) ∉ KSet"end EndMarker"
        if curkind(ps) == K";"
            advance!(ps)
            continue
        end
        push!(stmts, parse_expr(ps, 0))
        curkind(ps) == K";" && advance!(ps)
    end
    curkind(ps) == K"end" && advance!(ps)
    return node(K"block", stmts)
end

#-------------------------------------------------------------------------------
# S-expression rendering (for debugging / tests).

function sexpr(n::SyntaxNode, str::AbstractString)
    if is_leaf(n)
        # Render leaves by their source text (operators included).
        return n.last_byte < n.first_byte ? string(n.kind) :
            String(SubString(str, n.first_byte, n.last_byte))
    elseif isempty(n.children)
        return string("(", n.kind, ")")
    else
        inner = join((sexpr(c, str) for c in n.children), " ")
        return string("(", n.kind, " ", inner, ")")
    end
end
