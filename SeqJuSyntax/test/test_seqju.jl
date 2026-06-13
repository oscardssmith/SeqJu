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

    @testset "item 2: array literals (one `array` head, dim-flagged)" begin
        # Value-position `[...]` builds an array; separators express shape with no
        # whitespace significance: comma=dim2, `;`=dim1, `;;`=dim3. Each grouping
        # node carries its dimension in a numeric flag.
        @test sx("[]") == "(array)"
        @test sx("[x]") == "(array x)"
        @test sx("[1, 2, 3]") == "(array-2 1 2 3)"
        @test sx("[1; 2; 3]") == "(array-1 1 2 3)"
        @test sx("[1, 2; 3, 4]") == "(array-1 (row-2 1 2) (row-2 3 4))"
        @test sx("[1, 2 ;; 3, 4]") == "(array-3 (row-2 1 2) (row-2 3 4))"
        @test sx("[1,2;3,4 ;; 5,6;7,8]") ==
            "(array-3 (row-1 (row-2 1 2) (row-2 3 4)) (row-1 (row-2 5 6) (row-2 7 8)))"
        # comprehensions still parse
        @test sx("[x for x in xs]") == "(comprehension (generator x (iteration (in x xs))))"
        # whitespace is insignificant: no separator => error
        @test_throws SeqJuSyntax.ParseError parsestmt(SyntaxNode, "[1 2]")

        # `expr[...]` is always indexing (`ref`); there is no typed-array syntax.
        @test sx("A[i]") == "(ref A i)"
        @test sx("A[1, 2]") == "(ref A 1 2)"
        @test sx("Float64[1, 2, 3]") == "(ref Float64 1 2 3)"
        @test sx("Int[]") == "(ref Int)"
        @test sx("Float64[x for x in xs]") ==
            "(typed_comprehension Float64 (generator x (iteration (in x xs))))"

        # brace-cat shares the same whitespace-insensitive grammar (reserved
        # outside type application; not lowered).
        @test sx("{a, b}") == "(braces a b)"
        @test sx("{}") == "(braces)"
        @test_throws SeqJuSyntax.ParseError parsestmt(SyntaxNode, "{a b}")
        # type application is a separate path and is unaffected
        @test sx("Vector{Int}") == "(curly Vector Int)"
    end

    @testset "item 4: `where` regularization" begin
        # Braces mandatory, comma-separated type-variable list, no whitespace.
        @test sx("x where {T}") == "(where x (braces T))"
        @test sx("x where {T, S}") == "(where x (braces T S))"
        @test sx("x where {T <: Real}") == "(where x (braces (<: T Real)))"
        # where-constrained unified function definition (items 1 + 4)
        @test sx("f(x) where {T} -> x") ==
            "(function (where (call f x) (braces T)) x)"
        perr(s) = (@test_throws SeqJuSyntax.ParseError parsestmt(SyntaxNode, s))
        perr("x where T")              # braces mandatory
        perr("x where {T} where {S}")  # no stacking
        perr("x where {T S}")          # whitespace insignificant: needs `,`
        perr("f(x) where {T} = 1")     # assignment trap: where-LHS not assignable
    end

    @testset "item 6: dropped keywords + labeled break/continue" begin
        perr(s) = (@test_throws SeqJuSyntax.ParseError parsestmt(SyntaxNode, s))
        # long-form `function … end` and `do` blocks are removed; the words are
        # now ordinary identifiers, so these no longer parse as definitions.
        perr("function f() end")
        perr("f(x) do y; y end")
        @test sx("function = 1") == "(= function 1)"
        @test sx("do = 1") == "(= do 1)"
        # the unified `->` definition form is unaffected
        @test sx("f(x) -> x") == "(function (call f x) x)"
        # `macro` keeps its definition form (deferred to macro2 work)
        @test sx("macro m(x) x end") == "(macro (call m x) (block x))"
        # labeled break/continue are always available (un-gated 1.14 feature)
        @test sx("break") == "(break)"
        @test sx("break outer") == "(break outer)"
        @test sx("continue loop") == "(continue loop)"
    end

    @testset "item 0: `begin…end` is the sole block; parens are not blocks" begin
        @test sx("begin a; b end") == "(block a b)"
        # parens are grouping/tuple only; `;` marks a named section, never a block
        @test sx("(a)") == "a"
        @test sx("(a * b)") == "(call-i a * b)"
        @test sx("(a; b)") == "(tuple-p a (parameters b))"
        @test sx("(x; y = 1)") == "(tuple-p x (parameters (= y 1)))"
        @test sx("(a, b; c = 1)") == "(tuple-p a b (parameters (= c 1)))"
        @test sx("(; a, b)") == "(tuple-p (parameters a b))"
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
