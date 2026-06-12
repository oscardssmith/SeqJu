using SeqJuSyntax
using SeqJuSyntax: parsestmt, sexpr
using Test

# Parse a statement and render it as an S-expression string for comparison.
sx(str) = sexpr(parsestmt(str), str)

@testset "parse" begin
    @testset "atoms" begin
        @test sx("42") == "42"
        @test sx("foo") == "foo"
        @test sx("3.14") == "3.14"
    end

    @testset "arithmetic precedence" begin
        @test sx("a + b") == "(+ a b)"
        @test sx("a + b * c") == "(+ a (* b c))"
        @test sx("a * b + c") == "(+ (* a b) c)"
        @test sx("a + b + c") == "(+ (+ a b) c)"      # left assoc
        @test sx("a ^ b ^ c") == "(^ a (^ b c))"      # right assoc
        @test sx("-a + b") == "(+ (- a) b)"           # unary minus
        @test sx("a - b - c") == "(- (- a b) c)"
    end

    @testset "assignment vs binding" begin
        @test sx("x = 1") == "(= x 1)"
        @test sx("x := 1") == "(:= x 1)"
        @test sx("x += 1") == "(op= x 1)"
        @test sx("x = a -> b") == "(= x (function a b))"   # arrow binds tighter than =
    end

    @testset "functions (-> )" begin
        @test sx("(a, b) -> a + b") == "(function (tuple a b) (+ a b))"
        @test sx("f(x) -> x * x") == "(function (call f x) (* x x))"
        @test sx("add(a, b) -> a + b") == "(function (call add a b) (+ a b))"
    end

    @testset "postfix: call, index, field, adjoint" begin
        @test sx("f(x, y)") == "(call f x y)"
        @test sx("a[i]") == "(ref a i)"
        @test sx("a.b") == "(. a b)"
        @test sx("A'") == "(' A)"
        @test sx("f(x)'") == "(' (call f x))"
        @test sx("a.b.c") == "(. (. a b) c)"
    end

    @testset "parens and tuples" begin
        @test sx("(a + b)") == "(+ a b)"          # grouping unwraps
        @test sx("(a, b)") == "(tuple a b)"
        @test sx("(a,)") == "(tuple a)"
        @test sx("()") == "(tuple)"
    end

    @testset "juxtaposition" begin
        @test sx("2x") == "(juxtapose 2 x)"
        @test sx("2x + 1") == "(+ (juxtapose 2 x) 1)"
        @test sx("2x * y") == "(* (juxtapose 2 x) y)"   # juxtapose tighter than *
        # number followed by `(` is a CALL (errors for a literal callee), not
        # juxtaposition — `expr(...)` is uniformly a call.
        @test sx("2(x + 1)") == "(call 2 (+ x 1))"
        @test sx("2x / 3") == "(/ (juxtapose 2 x) 3)"   # numerator-side: ok
        @test sx("2 \\ 3x") == "(\\ 2 (juxtapose 3 x))" # numerator-side: ok
    end

    @testset "juxtaposition-as-divisor errors (item 3)" begin
        @test sx("1 / 2x") == "(/ 1 (ErrorJuxtaposedDivisor (juxtapose 2 x)))"
        @test sx("2x \\ 3") == "(\\ (ErrorJuxtaposedDivisor (juxtapose 2 x)) 3)"
    end

    @testset "begin blocks" begin
        @test sx("begin a; b end") == "(block a b)"
        @test sx("begin a end") == "(block a)"
        @test sx("begin x = 1; x + 1 end") == "(block (= x 1) (+ x 1))"
    end

    @testset "type annotations (::)" begin
        @test sx("x::Int") == "(:: x Int)"
        @test sx("f(x::Int)") == "(call f (:: x Int))"
        @test sx("a + b::Int") == "(+ a (:: b Int))"          # :: binds tighter than +
        @test sx("x::Array{Int}") == "(:: x (curly Array Int))"
        # return-type annotation folds into the function signature
        @test sx("(a, b)::Float64 -> a + b") ==
            "(function (:: (tuple a b) Float64) (+ a b))"
        @test sx("add(a::Int, b)::Float64 -> a + b") ==
            "(function (:: (call add (:: a Int) b) Float64) (+ a b))"
    end

    @testset "array literals" begin
        @test sx("[1, 2, 3]") == "(vect 1 2 3)"
        @test sx("[]") == "(vect)"
        @test sx("[1; 2; 3]") == "(vect 1 2 3)"               # single level -> 1-D
        @test sx("[1, 2; 3, 4]") == "(ncat (row 1 2) (row 3 4))"
        @test sx("[a]") == "(vect a)"
        # `[` after a value is indexing (ref), not an array literal
        @test sx("A[1, 2]") == "(ref A 1 2)"
    end

    @testset "match (item 12)" begin
        @test sx("match x\n ::Float64 -> 20\n _ -> 8\nend") ==
            "(match x (arm (:: Float64) 20) (arm _ 8))"
        @test sx("match v\n y::String -> sizeof(y)\nend") ==
            "(match v (arm (:: y String) (call sizeof y)))"
        # `match` is contextual: an identifier when not heading an expression
        @test sx("match = 5") == "(= match 5)"
        @test sx("match(x)") == "(call match x)"
    end
end
