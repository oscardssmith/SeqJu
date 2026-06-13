using SeqJuSyntax
using SeqJuSyntax: SyntaxNode, parsestmt
using Test

# Stage 2: behaviors that have been morphed from the JuliaSyntax baseline toward
# seqju's grammar. Each testset corresponds to a syntax-spec item. (sexpr flag
# suffixes like -p/-i are JuliaSyntax's display for parens/infix; the underlying
# kinds are what matter.)
sx(str) = string(parsestmt(SyntaxNode, str))

@testset "seqju grammar" begin
    @testset "item 1: unified function definitions (`->`)" begin
        # `->` is the function-definition operator; head is `function`.
        @test sx("(a, b) -> a + b") == "(function (tuple-p a b) (call-i a + b))"
        @test sx("f(x) -> x*x") == "(function (call f x) (call-i x * x))"
        @test sx("add(a, b) -> a + b") == "(function (call add a b) (call-i a + b))"
        # return-type annotation folds into the signature
        @test sx("add(a::Int, b)::Float64 -> a + b") ==
            "(function (::-i (call add (::-i a Int) b) Float64) (call-i a + b))"
    end

    @testset "item 15: := binding introduction" begin
        @test sx("x := 1") == "(:= x 1)"
    end
end
