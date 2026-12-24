module lexer;

import std.ascii;
import std.conv;
import std.algorithm;

enum TokenType {
    Identifier, Number, StringLiteral,
    KwImport, KwReturn, KwIf, KwElse, KwWhile, KwForeach, KwBreak, KwContinue,
    KwInt, KwFloat, KwBool, KwString, KwAuto, KwMod, KwTrue, KwFalse, KwStruct, Dollar, KwFree, KwOperator, KwFor, KwSwitch, KwCase, KwDefault, KwConst, KwExtern, KwVoid, Colon, KwUnion, KwNull, Arrow, Amp,
    KwTry, KwCatch, KwThrow, KwAssert, KwScope, KwEnum, KwFunction, KwChar, KwByte, KwLong, KwUint, KwUlong, KwShl, KwShr, CharLiteral, Pipe, Caret, Question, AmpAssign, PipeAssign, CaretAssign,
    Shr, Tilde, TildeAssign, Dot, LBracket, RBracket,
    Scope, Shl, DotDot, Semicolon, Comma,
    Assign, PlusAssign, MinusAssign, StarAssign, SlashAssign, PlusPlus, MinusMinus,
    Plus, Minus, Star, Slash, Not, AndAnd, OrOr,
    EqualEqual, NotEqual, Less, Greater, LessEqual, GreaterEqual,
    LParen, RParen, LBrace, RBrace, EOF
}

struct Token {
    TokenType type;
    string value;
    size_t line;
}

class Lexer {
    private string src;
    private size_t pos = 0;
    private size_t line = 1;

    this(string src) { this.src = src; }

    Token[] tokenize() {
        TokenType[string] keywords = [
            "import": TokenType.KwImport, "return": TokenType.KwReturn,
            "if": TokenType.KwIf, "else": TokenType.KwElse,
            "while": TokenType.KwWhile, "foreach": TokenType.KwForeach,
            "break": TokenType.KwBreak, "continue": TokenType.KwContinue,
            "int": TokenType.KwInt, "string": TokenType.KwString,
            "auto": TokenType.KwAuto, "float": TokenType.KwFloat, "bool": TokenType.KwBool,
            "struct": TokenType.KwStruct, "free": TokenType.KwFree, "operator": TokenType.KwOperator, "for": TokenType.KwFor, "switch": TokenType.KwSwitch,
            "case": TokenType.KwCase, "default": TokenType.KwDefault, "const": TokenType.KwConst,
            "extern": TokenType.KwExtern, "void": TokenType.KwVoid, "union": TokenType.KwUnion, "null": TokenType.KwNull, "true": TokenType.KwTrue, "false": TokenType.KwFalse, "mod": TokenType.KwMod,
            "try": TokenType.KwTry, "catch": TokenType.KwCatch, "throw": TokenType.KwThrow, "assert": TokenType.KwAssert,
            "scope": TokenType.KwScope, "enum": TokenType.KwEnum, "function": TokenType.KwFunction, "char": TokenType.KwChar, "byte": TokenType.KwByte, "long": TokenType.KwLong, "uint": TokenType.KwUint,
            "ulong": TokenType.KwUlong, "shl": TokenType.KwShl, "shr": TokenType.KwShr
        ];
        TokenType[string] pairs = [
            "::": TokenType.Scope, "<<": TokenType.Shl, "..": TokenType.DotDot,
            "==": TokenType.EqualEqual, "!=": TokenType.NotEqual,
            "<=": TokenType.LessEqual, ">=": TokenType.GreaterEqual,
            "+=": TokenType.PlusAssign, "-=": TokenType.MinusAssign,
            "*=": TokenType.StarAssign, "/=": TokenType.SlashAssign,
            "++": TokenType.PlusPlus, "--": TokenType.MinusMinus,
            ">>": TokenType.Shr, "~=": TokenType.TildeAssign, "->": TokenType.Arrow, "&=": TokenType.AmpAssign, "|=": TokenType.PipeAssign, "^=": TokenType.CaretAssign, "&&": TokenType.AndAnd, "||": TokenType.OrOr
        ];
        TokenType[char] singles = [
            ';': TokenType.Semicolon, '~': TokenType.Tilde, '.': TokenType.Dot, '$': TokenType.Dollar, '|': TokenType.Pipe, '^': TokenType.Caret, '?': TokenType.Question, ':': TokenType.Colon, '&': TokenType.Amp,
            '[': TokenType.LBracket, ']': TokenType.RBracket, ',': TokenType.Comma, '=': TokenType.Assign,
            '+': TokenType.Plus, '-': TokenType.Minus, '*': TokenType.Star,
            '/': TokenType.Slash, '!': TokenType.Not,
            '<': TokenType.Less, '>': TokenType.Greater,
            '(': TokenType.LParen, ')': TokenType.RParen,
            '{': TokenType.LBrace, '}': TokenType.RBrace
        ];

        Token[] tokens;
        while (pos < src.length) {
            char c = src[pos];
            if (c == '\n') { pos++; line++; continue; }
            if (isWhite(c)) { pos++; continue; }
            if (c == '%') {
                while (pos < src.length && src[pos] != '\n') pos++;
                continue;
            }
            if (c == '"') {
                pos++; size_t start = pos;
                while (pos < src.length && src[pos] != '"' && src[pos] != '\n') {
                    if (src[pos] == '\\' && pos + 1 < src.length) pos++;
                    pos++;
                }
                if (pos >= src.length || src[pos] != '"')
                    throw new Exception("Lexer Error on line " ~ to!string(line) ~ ": Unterminated string");
                tokens ~= Token(TokenType.StringLiteral, src[start .. pos], line);
                pos++;
                continue;
            }
            if (isAlpha(c) || c == '_') {
                size_t start = pos;
                while (pos < src.length && (isAlphaNum(src[pos]) || src[pos] == '_')) pos++;
                string val = src[start .. pos];
                tokens ~= Token(keywords.get(val, TokenType.Identifier), val, line);
                continue;
            }
            if (c == '\'') {
                pos++; size_t start = pos;
                while (pos < src.length && src[pos] != '\'' && src[pos] != '\n') {
                    if (src[pos] == '\\' && pos + 1 < src.length) pos++;
                    pos++;
                }
                if (pos >= src.length || src[pos] != '\'' || pos == start)
                    throw new Exception("Lexer Error on line " ~ to!string(line) ~ ": A character needs one letter between quotes, like 'a'");
                tokens ~= Token(TokenType.CharLiteral, src[start .. pos], line);
                pos++;
                continue;
            }
            if (isDigit(c)) {
                size_t start = pos;
                if (c == '0' && pos + 1 < src.length && (src[pos+1] == 'x' || src[pos+1] == 'X' || src[pos+1] == 'b' || src[pos+1] == 'B')) {
                    bool hex = src[pos+1] == 'x' || src[pos+1] == 'X';
                    pos += 2;
                    while (pos < src.length && (hex ? isHexDigit(src[pos]) : (src[pos] == '0' || src[pos] == '1'))) pos++;
                    tokens ~= Token(TokenType.Number, src[start .. pos], line);
                    continue;
                }
                while (pos < src.length && isDigit(src[pos])) pos++;
                if (pos + 1 < src.length && src[pos] == '.' && isDigit(src[pos+1])) {
                    pos++;
                    while (pos < src.length && isDigit(src[pos])) pos++;
                }
                string num = src[start .. pos];
                while (num.length > 1 && num[0] == '0' && num[1] != '.') num = num[1 .. $];
                tokens ~= Token(TokenType.Number, num, line);
                continue;
            }
            if (pos + 1 < src.length && src[pos .. pos+2] in pairs) {
                tokens ~= Token(pairs[src[pos .. pos+2]], src[pos .. pos+2], line);
                pos += 2;
                continue;
            }
            if (c !in singles)
                throw new Exception("Lexer Error on line " ~ to!string(line) ~ ": Unexpected character '" ~ c ~ "'");
            tokens ~= Token(singles[c], src[pos .. pos+1], line);
            pos++;
        }
        tokens ~= Token(TokenType.EOF, "", line);
        return tokens;
    }
}

