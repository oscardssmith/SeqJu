module SeqJuSyntax

# A parser for seqju, ported from JuliaSyntax.jl. Stage 1 is a faithful clone
# (parses Julia-as-is) to establish a known-good baseline; the grammar is then
# morphed toward seqju incrementally. Base-integration hooks and the Expr
# converter are intentionally omitted.

macro _public(syms)
    if VERSION >= v"1.11"
        names = syms isa Symbol ? [syms] : syms.args
        esc(Expr(:public, names...))
    else
        nothing
    end
end

# Parsing
export parseall, parseatom, parsestmt
@_public parse!, ParseStream, build_tree

# Tokenization
export Token, tokenize, untokenize

# Source files
@_public sourcefile, byte_range, char_range, first_byte, last_byte, filename,
    source_line, source_location, sourcetext, highlight
export SourceFile
@_public source_line_range

# Kinds and flags
export @K_str, kind
@_public Kind
@_public PrecedenceLevel, PREC_NONE, PREC_ASSIGNMENT,
    PREC_PAIRARROW, PREC_CONDITIONAL, PREC_ARROW, PREC_LAZYOR, PREC_LAZYAND,
    PREC_COMPARISON, PREC_PIPE_LT, PREC_PIPE_GT, PREC_COLON, PREC_PLUS,
    PREC_BITSHIFT, PREC_TIMES, PREC_RATIONAL, PREC_POWER, PREC_DECL,
    PREC_WHERE, PREC_DOT, PREC_QUOTE, PREC_UNICODE_OPS, PREC_COMPOUND_ASSIGN,
    generic_operators_by_level
@_public flags, SyntaxHead, head, is_trivia, is_prefix_call, is_infix_op_call,
    is_prefix_op_call, is_postfix_op_call, is_dotted, is_decorated,
    numeric_flags, has_flags

# Syntax trees
@_public is_leaf, numchildren, children
export SyntaxNode
@_public GreenNode, RedTreeCursor, GreenTreeCursor, span

include("utils.jl")
include("julia/kinds.jl")
include("julia/tokenize.jl")
include("core/source_files.jl")
include("core/diagnostics.jl")
include("core/parse_stream.jl")
include("core/tree_cursors.jl")
include("julia/julia_parse_stream.jl")
include("julia/parser.jl")
include("julia/parser_api.jl")
include("julia/literal_parsing.jl")
include("porcelain/green_node.jl")
include("porcelain/syntax_node.jl")

end # module SeqJuSyntax
