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

    @testset "item 1: `=` is assignment-only (no short function form)" begin
        # `=` never defines a function and its target must be a valid lvalue,
        # checked at parse time. Valid lvalues parse normally:
        @test sx("x = 1") == "(= x 1)"
        @test sx("a.b = 1") == "(= (. a b) 1)"
        @test sx("a[i] = 1") == "(= (ref a i) 1)"
        @test sx("(a, b) = c") == "(= (tuple-p a b) c)"
        @test sx("x::Int = 1") == "(= (::-i x Int) 1)"
        @test sx("(x) = 1") == "(= x 1)"
        # Non-lvalue targets are loud parse errors (whole lvalue class, not just
        # the removed short-function form):
        perr(s) = (@test_throws SeqJuSyntax.ParseError parsestmt(SyntaxNode, s))
        perr("f(x) = x^2")            # call (was the short-func form)
        perr("f(x) = x + 1  # hi\n")
        perr("a + b = 3")             # operator call
        perr("1 = 2")                 # literal
        perr("(a + b) = 3")           # parenthesized non-lvalue
        perr("f(x)::T = 1")           # typed call
        perr("a + b += 1")            # compound assignment, non-lvalue
    end

    @testset "item 3: juxtaposition" begin
        perr(s) = (@test_throws SeqJuSyntax.ParseError parsestmt(SyntaxNode, s))
        # numeric literal + identifier is still juxtaposition multiply
        @test sx("2x") == "(juxtapose 2 x)"
        @test sx("2x^2") == "(juxtapose 2 (call-i x ^ 2))"
        # numeric literal + `(` is a call of a literal number => error
        perr("2(x+1)")
        # juxtaposed product as a divisor (without parens) => error
        perr("1/2x")
        perr("1//2x")
        perr("2x\\3")
        # ok: juxtaposition on the numerator side / left-to-right agrees
        @test sx("2x/3") == "(call-i (juxtapose 2 x) / 3)"
        @test sx("2\\3x") == "(call-i 2 \\ (juxtapose 3 x))"
    end

    @testset "item 15: := binding introduction" begin
        @test sx("x := 1") == "(:= x 1)"
    end

    @testset "item 15: `local` / `global` removed" begin
        # Both keywords are removed; `:=` introduces and `=` assigns. They are no
        # longer reserved — just ordinary identifiers.
        @test sx("local") == "local"
        @test sx("local = 1") == "(= local 1)"
        @test sx("global = 1") == "(= global 1)"
        # `local x` is now two adjacent identifiers, which is a loud error (the
        # old `local x = 1` declaration form no longer parses).
        perr(s) = (@test_throws SeqJuSyntax.ParseError parsestmt(SyntaxNode, s))
        perr("local x = 1")
        perr("global y = 1")
        # `const` itself is unaffected
        @test sx("const x = 1") == "(const (= x 1))"
    end
end
