module SeqJuSyntax

# A fresh parser for seqju, closely following JuliaSyntax's architecture.
# Grammar-agnostic infrastructure (the green tree / parse stream / source files)
# is copied from JuliaSyntax; the kind list, tokenizer, and parser encode
# seqju's own (simpler) grammar.

export @K_str, @KSet_str, Kind, kind

include("utils.jl")
include("kinds.jl")
include("tokenize.jl")
include("parser.jl")

end # module SeqJuSyntax
