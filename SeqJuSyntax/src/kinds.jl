# Definition of the Kind type — type tags for tokens and syntax-tree nodes.
#
# Adapted from JuliaSyntax.jl (src/julia/kinds.jl). The Kind *mechanism* is
# copied; the *list* of kinds is seqju-specific (see register_kinds! below).

"""
    K"name"
    Kind(namestr)

`Kind` is a type tag for tokens and interior nodes of a syntax tree — our own
explicit sum type for syntax nodes, kept outside the Julia type system so that
nodes are unityped (and thus efficient) from the compiler's point of view.

Naming rules:
* Kinds corresponding to exactly one textual form use that text (keywords like
  K"for", operators like K"*").
* Kinds representing many textual forms use UpperCamelCase (K"Identifier").
* Delimiter-only kinds are all uppercase.
"""
primitive type Kind 16 end

const _kind_str_to_int = Dict{String,UInt16}()
const _kind_int_to_str = Dict{UInt16,String}()
const _kind_modules = Dict{Int,Union{Symbol,Module}}(
    0=>nameof(@__MODULE__),
)
# Number of bits reserved for kind ids belonging to a single module
const _kind_nbits = 10
const _kind_module_id_max = typemax(UInt16) >> _kind_nbits

function Kind(x::Integer)
    if x < 0 || x > typemax(UInt16)
        throw(ArgumentError("Kind out of range: $x"))
    end
    return Base.bitcast(Kind, convert(UInt16, x))
end

function Kind(s::AbstractString)
    i = get(_kind_str_to_int, s) do
        error("unknown Kind name $(repr(s))")
    end
    Kind(i)
end

Base.string(x::Kind) = get(_kind_int_to_str, reinterpret(UInt16, x), "<error: unknown kind>")
Base.print(io::IO, x::Kind) = print(io, string(x))
Base.isless(x::Kind, y::Kind) = reinterpret(UInt16, x) < reinterpret(UInt16, y)
function Base.show(io::IO, k::Kind)
    print(io, "K\"", k, "\"")
end

function _register_kinds_names!(int_to_kindstr, kind_str_to_int, module_id, names)
    # BEGIN_/END_ markers alias the first/last kind in their category, so a
    # category can be range-tested with `BEGIN_x <= k <= END_x`.
    i = 0
    for name in names
        normal_kind = false
        if startswith(name, "BEGIN_")
            j = i
        elseif startswith(name, "END_")
            j = i - 1
        else
            normal_kind = true
            j = i
            i += 1
        end
        kind_int = (module_id << _kind_nbits) | j
        push!(kind_str_to_int, name=>kind_int)
        if normal_kind
            push!(int_to_kindstr, kind_int=>name)
        end
    end
end

function register_kinds!(mod, module_id, names)
    if module_id > _kind_module_id_max
        error("Kind module id $module_id is out of range")
    elseif length(names) >= 1 << _kind_nbits
        error("Too many kind names")
    end
    _kind_modules[module_id] = mod
    _register_kinds_names!(_kind_int_to_str, _kind_str_to_int, module_id, names)
end

"""
    K"s"

The kind of a token or AST node with string "s". E.g. K")" is the right paren
token; K"block" is a begin-end block node.
"""
macro K_str(s)
    Kind(s)
end

"""
A set of kinds usable with `in`, e.g. `k in KSet"+ - *"`.
"""
macro KSet_str(str)
    kinds = [Kind(s) for s in split(str)]
    quote
        ($(kinds...),)
    end
end

"""
    kind(x)

Return the `Kind` of `x`.
"""
kind(k::Kind) = k

#-------------------------------------------------------------------------------
# Kinds used by SeqJuSyntax.
#
# Curated starter list reflecting seqju's design decisions. Notably absent vs
# Julia: `function`, `do`, `local`, `global`, `goto` (see the syntax spec).
# Notably added: `:=` (binding introduction). `match` is a contextual keyword.
register_kinds!(SeqJuSyntax, 0, [
    "None"         # Placeholder for absence of a kind
    "EndMarker"    # EOF

    # Trivia
    "Comment"
    "Whitespace"
    "NewlineWs"    # newline-containing whitespace

    # Identifiers
    "BEGIN_IDENTIFIERS"
        "Identifier"
    "END_IDENTIFIERS"

    "BEGIN_KEYWORDS"
        "begin"
        "break"
        "const"
        "continue"
        "export"
        "for"
        "if"
        "import"
        "module"
        "quote"
        "return"
        "struct"
        "using"
        "while"
        "BEGIN_BLOCK_CONTINUATION_KEYWORDS"
            "else"
            "elseif"
            "end"
        "END_BLOCK_CONTINUATION_KEYWORDS"
        "BEGIN_CONTEXTUAL_KEYWORDS"
            "abstract"
            "as"
            "match"
            "mutable"
            "primitive"
            "type"
        "END_CONTEXTUAL_KEYWORDS"
    "END_KEYWORDS"

    "BEGIN_LITERAL"
        "BEGIN_NUMBERS"
            "Integer"
            "Float"
            "Float32"
        "END_NUMBERS"
        "String"
        "Char"
        "true"
        "false"
    "END_LITERAL"

    "BEGIN_DELIMITERS"
        "("
        ")"
        "["
        "]"
        "{"
        "}"
        ","
        ";"
        "@"
    "END_DELIMITERS"

    "BEGIN_OPS"
        "Operator"     # Generic/unspecified operator
        "ErrorInvalidOperator"
        "BEGIN_ASSIGNMENTS"
            "="
            ":="       # binding introduction (seqju)
            "op="      # compound assignment, e.g. +=
        "END_ASSIGNMENTS"
        "->"           # function literal / match arm
        "=>"           # pair
        "BEGIN_COMPARISON"
            "<:"
            ">:"
            "=="
            "!="
            "<"
            "<="
            ">"
            ">="
        "END_COMPARISON"
        "in"
        "isa"
        "where"
        ":"            # range / colon
        "BEGIN_PLUS"
            "+"
            "-"
        "END_PLUS"
        "BEGIN_TIMES"
            "*"
            "/"
            "//"
            "\\"
            "%"
        "END_TIMES"
        "^"
        "::"           # type annotation / decl
        "."
        "'"            # postfix adjoint
    "END_OPS"

    # Node kinds. Keyword/operator kinds double as node kinds (an `if`-node has
    # head K"if", a `where`-node has head K"where"), so only *non-keyword* node
    # names are listed here to avoid name collisions.
    "BEGIN_SYNTAX_KINDS"
        "block"
        "call"
        "comparison"
        "curly"          # type application T{...}
        "juxtapose"      # numeric juxtaposition like 2x
        "string"
        "char"
        "parameters"     # the named section after ; in f(a; b=1)
        "kw"             # keyword argument a=b
        "toplevel"
        "tuple"
        "named_tuple"
        "ref"            # indexing A[...]
        "vect"           # 1-D array literal [a, b, c]
        "ncat"           # N-D array literal with ; ;; etc.
        "row"
        "parens"
        "function"       # function literal (named or anonymous): (params) -> body
        "arm"            # a single match arm: pattern -> result
        "generator"
        "filter"
        "comprehension"
    "END_SYNTAX_KINDS"

    "BEGIN_ERRORS"
        "ErrorEofMultiComment"
        "ErrorInvalidNumericConstant"
        "ErrorInvalidEscapeSequence"
        "ErrorJuxtaposedDivisor"   # seqju: juxtaposition used as a divisor (1/2x)
        "error"
    "END_ERRORS"

    "TOMBSTONE"    # Removed node (used internally by the parse stream)
])

#-------------------------------------------------------------------------------
# Kind range predicates

is_identifier(k::Kind) = K"BEGIN_IDENTIFIERS" <= k <= K"END_IDENTIFIERS"
is_keyword(k::Kind) = K"BEGIN_KEYWORDS" <= k <= K"END_KEYWORDS"
is_block_continuation_keyword(k::Kind) = K"BEGIN_BLOCK_CONTINUATION_KEYWORDS" <= k <= K"END_BLOCK_CONTINUATION_KEYWORDS"
is_contextual_keyword(k::Kind) = K"BEGIN_CONTEXTUAL_KEYWORDS" <= k <= K"END_CONTEXTUAL_KEYWORDS"
is_literal(k::Kind) = K"BEGIN_LITERAL" <= k <= K"END_LITERAL"
is_number(k::Kind)  = K"BEGIN_NUMBERS" <= k <= K"END_NUMBERS"
is_operator(k::Kind) = K"BEGIN_OPS" <= k <= K"END_OPS"
is_prec_assignment(k::Kind) = K"BEGIN_ASSIGNMENTS" <= k <= K"END_ASSIGNMENTS"
is_prec_comparison(k::Kind) = K"BEGIN_COMPARISON" <= k <= K"END_COMPARISON"
is_syntax_kind(k::Kind) = K"BEGIN_SYNTAX_KINDS" <= k <= K"END_SYNTAX_KINDS"
is_error(k::Kind) = K"BEGIN_ERRORS" <= k <= K"END_ERRORS"

is_identifier(x) = is_identifier(kind(x))
is_keyword(x) = is_keyword(kind(x))
is_contextual_keyword(x) = is_contextual_keyword(kind(x))
is_literal(x) = is_literal(kind(x))
is_operator(x) = is_operator(kind(x))
is_error(x) = is_error(kind(x))
