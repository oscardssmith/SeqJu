using SeqJuSyntax
using SeqJuSyntax: kind, is_keyword, is_operator, is_literal, is_number,
    is_contextual_keyword, is_prec_assignment, is_identifier, is_error
using Test

@testset "SeqJuSyntax" begin
    include("test_tokenize.jl")
    include("test_parse.jl")

    @testset "Kind machinery" begin
        # Round-tripping names <-> kinds
        @test K"begin" isa Kind
        @test string(K"->") == "->"
        @test Kind("if") == K"if"
        @test kind(K"+") == K"+"

        # KSet membership
        @test K"+" in KSet"+ - *"
        @test !(K"/" in KSet"+ - *")
    end

    @testset "Range predicates" begin
        @test is_keyword(K"begin")
        @test is_keyword(K"for")
        @test !is_keyword(K"Identifier")

        @test is_operator(K"+")
        @test is_operator(K"->")
        @test is_operator(K":=")
        @test !is_operator(K"begin")

        @test is_prec_assignment(K"=")
        @test is_prec_assignment(K":=")
        @test !is_prec_assignment(K"+")

        @test is_literal(K"Integer")
        @test is_number(K"Float")
        @test !is_number(K"String")
        @test is_literal(K"String")

        @test is_contextual_keyword(K"match")
        @test !is_contextual_keyword(K"if")

        @test is_identifier(K"Identifier")
        @test is_error(K"ErrorJuxtaposedDivisor")
        @test is_error(K"error")
    end
end
