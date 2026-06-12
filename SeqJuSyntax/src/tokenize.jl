# A focused tokenizer for seqju.
#
# Unlike JuliaSyntax's tokenizer (which is large and handles Julia's full
# operator/number/string zoo), this is a compact tokenizer covering the seqju
# constructs we currently parse. It emits trivia tokens (whitespace, newlines,
# comments) so that whitespace-adjacency is available for juxtaposition and the
# adjoint `'` decision (syntax spec item 8). It will grow as the grammar does.

"""
    Token

A lexical token: a `Kind` plus the inclusive char-index span `[first_byte,
last_byte]` into the source string. The trailing `EndMarker` token has an empty
span (`last_byte < first_byte`).
"""
struct Token
    kind::Kind
    first_byte::Int
    last_byte::Int
end

kind(t::Token) = t.kind

"""
    untokenize(t::Token, str) -> SubString

The source text spanned by `t`.
"""
function untokenize(t::Token, str::AbstractString)
    t.last_byte < t.first_byte ? SubString(str, 1, 0) :
        SubString(str, t.first_byte, t.last_byte)
end

# Hard keywords (contextual keywords like `match`/`mutable` tokenize as
# identifiers and are recognized by the parser).
const _HARD_KEYWORDS = Set([
    "begin", "break", "const", "continue", "export", "for", "if", "import",
    "module", "quote", "return", "struct", "using", "while", "else", "elseif",
    "end",
])

_is_id_start(c::Char) = c == '_' || Base.is_id_start_char(c)
_is_id_char(c::Char) = c == '_' || c == '!' || Base.is_id_char(c)
_is_space(c::Char) = c == ' ' || c == '\t'
_is_digit(c::Char) = '0' <= c <= '9'

# Token kinds that "end a value" — after one (with no intervening space) a `'`
# is a postfix adjoint rather than a char-literal opener.
_is_value_ender(k::Kind) =
    k == K"Identifier" || is_number(k) || k == K"String" || k == K"Char" ||
    k == K")" || k == K"]" || k == K"}" || k == K"'"

"""
    tokenize(str::AbstractString) -> Vector{Token}

Tokenize `str`, including trivia tokens, terminated by an `EndMarker`.
"""
function tokenize(str::AbstractString)
    tokens = Token[]
    n = ncodeunits(str)
    pos = 1
    prev_sig = K"None"     # last significant (non-trivia) token kind
    space_before = true    # trivia (or BOF) immediately precedes `pos`

    # Advance one char; return the new position.
    adv(p) = nextind(str, p)
    # Last char-start index of a token starting at `start` and ending just
    # before `p` (i.e. the char before position `p`).
    lastidx(start, p) = p > start ? prevind(str, p) : start

    emit_sig!(k, start, p) = begin
        push!(tokens, Token(k, start, lastidx(start, p)))
        prev_sig = k
        space_before = false
    end
    emit_trivia!(k, start, p) = begin
        push!(tokens, Token(k, start, lastidx(start, p)))
        space_before = true
    end

    while pos <= n
        c = str[pos]
        start = pos

        if _is_space(c)
            p = pos
            while p <= n && _is_space(str[p]); p = adv(p); end
            emit_trivia!(K"Whitespace", start, p); pos = p

        elseif c == '\n' || c == '\r'
            p = pos
            # consume a run of newline/space whitespace as one NewlineWs
            while p <= n && (str[p] == '\n' || str[p] == '\r' || _is_space(str[p]))
                p = adv(p)
            end
            emit_trivia!(K"NewlineWs", start, p); pos = p

        elseif c == '#'
            p = pos
            while p <= n && str[p] != '\n'; p = adv(p); end
            emit_trivia!(K"Comment", start, p); pos = p

        elseif _is_id_start(c)
            p = pos
            while p <= n && _is_id_char(str[p]); p = adv(p); end
            word = str[start:prevind(str, p)]
            k = word == "true"  ? K"true"  :
                word == "false" ? K"false" :
                word in _HARD_KEYWORDS ? Kind(word) : K"Identifier"
            emit_sig!(k, start, p); pos = p

        elseif _is_digit(c)
            p = pos
            while p <= n && _is_digit(str[p]); p = adv(p); end
            isfloat = false
            # fractional part: '.' followed by a digit
            if p <= n && str[p] == '.' && p < n && _is_digit(str[nextind(str, p)])
                isfloat = true
                p = adv(p)
                while p <= n && _is_digit(str[p]); p = adv(p); end
            end
            # exponent: e/E [+-]? digits
            if p <= n && (str[p] == 'e' || str[p] == 'E')
                q = adv(p)
                if q <= n && (str[q] == '+' || str[q] == '-'); q = adv(q); end
                if q <= n && _is_digit(str[q])
                    isfloat = true
                    p = q
                    while p <= n && _is_digit(str[p]); p = adv(p); end
                end
            end
            emit_sig!(isfloat ? K"Float" : K"Integer", start, p); pos = p

        elseif c == '"'
            p = adv(pos)
            while p <= n && str[p] != '"'
                p = str[p] == '\\' ? adv(adv(p)) : adv(p)
            end
            p = p <= n ? adv(p) : p   # consume closing quote if present
            emit_sig!(K"String", start, p); pos = p

        elseif c == '\''
            if _is_value_ender(prev_sig) && !space_before
                # postfix adjoint operator
                emit_sig!(K"'", start, adv(pos)); pos = adv(pos)
            else
                # char literal
                p = adv(pos)
                while p <= n && str[p] != '\''
                    p = str[p] == '\\' ? adv(adv(p)) : adv(p)
                end
                p = p <= n ? adv(p) : p   # consume closing quote
                emit_sig!(K"Char", start, p); pos = p
            end

        else
            k, len = _match_operator(str, pos, n)
            p = pos
            for _ in 1:len; p = adv(p); end
            emit_sig!(k, start, p); pos = p
        end
    end

    push!(tokens, Token(K"EndMarker", n + 1, n))
    return tokens
end

# Match an operator/delimiter at `pos`. Returns (kind, char_length).
function _match_operator(str, pos, n)
    c = str[pos]
    nextc = pos < n ? str[nextind(str, pos)] : '\0'

    # two-character operators
    if c == ':' && nextc == '='; return (K":=", 2); end
    if c == ':' && nextc == ':'; return (K"::", 2); end
    if c == '-' && nextc == '>'; return (K"->", 2); end
    if c == '=' && nextc == '>'; return (K"=>", 2); end
    if c == '=' && nextc == '='; return (K"==", 2); end
    if c == '!' && nextc == '='; return (K"!=", 2); end
    if c == '<' && nextc == '='; return (K"<=", 2); end
    if c == '>' && nextc == '='; return (K">=", 2); end
    if c == '<' && nextc == ':'; return (K"<:", 2); end
    if c == '>' && nextc == ':'; return (K">:", 2); end
    if c == '/' && nextc == '/'; return (K"//", 2); end
    # compound assignment: <op>=  (excluding the comparisons handled above)
    if nextc == '=' && c in ('+', '-', '*', '/', '\\', '%', '^')
        return (K"op=", 2)
    end

    # single-character tokens
    c == '=' && return (K"=", 1)
    c == '+' && return (K"+", 1)
    c == '-' && return (K"-", 1)
    c == '*' && return (K"*", 1)
    c == '/' && return (K"/", 1)
    c == '\\' && return (K"\\", 1)
    c == '%' && return (K"%", 1)
    c == '^' && return (K"^", 1)
    c == ':' && return (K":", 1)
    c == '.' && return (K".", 1)
    c == '<' && return (K"<", 1)
    c == '>' && return (K">", 1)
    c == '(' && return (K"(", 1)
    c == ')' && return (K")", 1)
    c == '[' && return (K"[", 1)
    c == ']' && return (K"]", 1)
    c == '{' && return (K"{", 1)
    c == '}' && return (K"}", 1)
    c == ',' && return (K",", 1)
    c == ';' && return (K";", 1)
    c == '@' && return (K"@", 1)

    return (K"ErrorInvalidOperator", 1)
end
