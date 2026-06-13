using SeqJuSyntax
using SeqJuSyntax: tokenize, Token, kind, untokenize
using Test

# Helper: kinds of the non-trivia tokens (drops whitespace/newline/comment),
# excluding the trailing EndMarker.
function sig_kinds(str)
    [kind(t) for t in tokenize(str)
        if !(kind(t) in KSet"Whitespace NewlineWs Comment EndMarker")]
end

# Helper: (kind, text) pairs of non-trivia tokens
function sig_toks(str)
    [(kind(t), untokenize(t, str)) for t in tokenize(str)
        if !(kind(t) in KSet"Whitespace NewlineWs Comment EndMarker")]
end

@testset "tokenize" begin
    @testset "identifiers and keywords" begin
        @test sig_kinds("foo") == [K"Identifier"]
        @test sig_kinds("if") == [K"if"]
        @test sig_kinds("for while begin end") == [K"for", K"while", K"begin", K"end"]
        # contextual keywords tokenize as identifiers
        @test sig_kinds("match") == [K"Identifier"]
        @test sig_kinds("mutable") == [K"Identifier"]
        @test sig_kinds("true false") == [K"true", K"false"]
    end

    @testset "numbers" begin
        @test sig_kinds("42") == [K"Integer"]
        @test sig_kinds("3.14") == [K"Float"]
        @test sig_kinds("1e9") == [K"Float"]
        @test sig_toks("42") == [(K"Integer", "42")]
    end

    @testset "operators" begin
        @test sig_kinds("a := b") == [K"Identifier", K":=", K"Identifier"]
        @test sig_kinds("a = b") == [K"Identifier", K"=", K"Identifier"]
        @test sig_kinds("a == b") == [K"Identifier", K"==", K"Identifier"]
        @test sig_kinds("a -> b") == [K"Identifier", K"->", K"Identifier"]
        @test sig_kinds("x::Int") == [K"Identifier", K"::", K"Identifier"]
        @test sig_kinds("a => b") == [K"Identifier", K"=>", K"Identifier"]
        @test sig_kinds("1 // 2") == [K"Integer", K"//", K"Integer"]
        @test sig_kinds("a <: b") == [K"Identifier", K"<:", K"Identifier"]
        @test sig_kinds("a .b") == [K"Identifier", K".", K"Identifier"]
    end

    @testset "delimiters" begin
        @test sig_kinds("(a, b)") ==
            [K"(", K"Identifier", K",", K"Identifier", K")"]
        @test sig_kinds("[1; 2]") ==
            [K"[", K"Integer", K";", K"Integer", K"]"]
        # ;; and ;;; tokenize as individual ; (parser counts the run)
        @test sig_kinds("a ;; b") == [K"Identifier", K";", K";", K"Identifier"]
    end

    @testset "strings" begin
        @test sig_kinds("\"hello\"") == [K"String"]
        @test sig_toks("\"hi\"")[1][1] == K"String"
    end

    @testset "adjoint vs char (item 8)" begin
        # value-ending token + no space => postfix adjoint
        @test sig_kinds("A'") == [K"Identifier", K"'"]
        @test sig_kinds("A''") == [K"Identifier", K"'", K"'"]
        @test sig_kinds("f(x)'") ==
            [K"Identifier", K"(", K"Identifier", K")", K"'"]
        # otherwise => char literal
        @test sig_kinds("'a'") == [K"Char"]
        @test sig_kinds("x = 'a'") == [K"Identifier", K"=", K"Char"]
        # space before ' => NOT adjoint (space-tight rule); opens a char
        @test sig_kinds("A 'a'") == [K"Identifier", K"Char"]
    end

    @testset "trivia and roundtrip" begin
        # untokenize over all tokens reproduces the source
        str = "f(x) -> x + 1  # comment\n"
        @test join(untokenize(t, str) for t in tokenize(str)) == str
    end
end
