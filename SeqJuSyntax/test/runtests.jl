using SeqJuSyntax
using SeqJuSyntax: SyntaxNode, parsestmt, parseall, sourcetext
using Test

# Stage 1 baseline: SeqJuSyntax is currently a faithful JuliaSyntax port and
# parses Julia-as-is. These smoke tests pin that the ported infrastructure
# (tokenizer, parse stream, green tree, SyntaxNode) works end to end.
#
# The seqju *grammar* targets live in seqju_target_parse.jl /
# seqju_target_tokenize.jl and are NOT run yet — they describe the behavior we
# morph toward in stage 2.

sx(str) = string(parsestmt(SyntaxNode, str))

@testset "SeqJuSyntax (stage 1: JuliaSyntax port baseline)" begin
    @test sx("a + b*c") == "(call-i a + (call-i b * c))"
    @test sx("f(x) = x^2") == "(function-= (call f x) (call-i x ^ 2))"
    @test sx("[1 2; 3 4]") == "(vcat (row 1 2) (row 3 4))"
    @test sx("x = 2y") == "(= x (juxtapose 2 y))"
    @test sx("a -> a + 1") == "(-> (tuple a) (call-i a + 1))"

    # tokenizer + green tree round-trips losslessly
    src = "f(x) = x + 1  # hi\n"
    @test sourcetext(parseall(SyntaxNode, src)) == src
end
