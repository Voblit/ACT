module parser;
/*

parser.d - ACT Parser. 



(C) 2026 Voblit McVoblit.

*/ 


import lexer;
import ast;
import std.conv;
import std.array : join;
import std.string : replace;
import std.algorithm : canFind, countUntil;
import std.string : startsWith, endsWith, indexOf;
import std.ascii : isDigit;

class GenericFn {
    string name, mod;
    string[] tparams, patterns;
    size_t start;
    Token[] tokens;
}

class GenericStruct {
    string name, mod;
    string[] tparams;
    size_t start;
    bool isUnion;
    Token[] tokens;
}

class InstInfo {
    string base;
    string[] args;
}

struct ExternFn {
    string ret;
    string[] types;
}

class Context {
    VarInfo[string] globals;
    string[string] opOwner;
    ExternFn[string] externs;
    string[][string] byName;
    string[string] cnames;
    ExprNode[][string] defaults;
    string[][string] paramTypes;
    string[string] returnTypes;
    bool[string] valueReturns;
    StructDef[string] structs;
    EnumDef[string] enums;
    string[string] structOwner;
    string[string] enumOwner;
    GenericFn[string] genericFns;
    GenericStruct[string] genericStructs;
    InstInfo[string] instOf;
    InstResult[string] instResults;
    bool[string] merged;
    Module[string] modules;
    int instDepth;
    bool finalPass = false;
}

struct Frame {
    ASTNode[] defers;
    bool isLoop, isSwitch;
}

class Parser {
    private Token[] tokens;
    private size_t idx = 0;
    private bool hasStd = false;
    private VarInfo[string] variables;
    private Context ctx;
    private string modName, currentFn, methodOf, instName;
    private string[string] typeBindings;
    private bool patternMode;
    private string[] explicitTypeArgs;
    private Module mod;
    private bool[string] opsDefined;
    private ExprNode[] dollar;
    private int tmpCounter = 0;
    private Frame[] frames;
    private int tryDepth = 0;
    string fileName = "";

    this(Token[] tokens, string modName, Context ctx) {
        this.tokens = tokens; this.modName = modName; this.ctx = ctx;
    }

    private string fullName(string mod, string name) { return mod.length ? mod ~ "::" ~ name : name; }
    private string cName(string mod, string name) { return "u_" ~ (mod.length ? mod ~ "__" : "") ~ name; }

    private Token peek() { return tokens[idx]; }
    private Token consume() { return tokens[idx++]; }

    private bool match(TokenType type) {
        if (peek().type == type) { idx++; return true; }
        return false;
    }

    private Token expect(TokenType type, string msg) {
        if (peek().type != type) fail(msg);
        return consume();
    }

    private void fail(string msg) {
        throw new Exception("Parser Error on line " ~ to!string(peek().line) ~ ": " ~ msg ~ " (Got: '" ~ peek().value ~ "')");
    }

    Module parseModule() {
        idx = 0;
        hasStd = false;
        mod = new Module();
        mod.name = modName;
        ctx.modules[modName] = mod;
        bool[string] seen;
        opsDefined.clear();
        while (peek().type != TokenType.EOF) {
            if (match(TokenType.KwImport)) { parseImport(); continue; }
            if (match(TokenType.KwStruct)) { parseStruct(false); continue; }
            if (match(TokenType.KwUnion)) { parseStruct(true); continue; }
            if (match(TokenType.KwEnum)) { parseEnum(); continue; }
            if (match(TokenType.KwExtern)) { parseExtern(); continue; }
            if (peek().type == TokenType.KwOperator) { mod.functions ~= parseFunctionDef(); continue; }
            if (startsGlobal()) {
                variables.clear();
                currentFn = "";
                mod.globals ~= cast(DeclNode)parseDecl(true);
                expect(TokenType.Semicolon, "Expected ';'");
                continue;
            }
            if (peek().value in ctx.structs) fail("That name is already a struct");
            if (peek().type == TokenType.Identifier && tokens[idx+1].type == TokenType.Less) { registerGenericFn(); continue; }
            mod.functions ~= parseFunctionDef();
        }
        return mod;
    }

    private bool startsQualifiedGenericType() {
        return idx + 3 < tokens.length &&
               peek().type == TokenType.Identifier &&
               tokens[idx+1].type == TokenType.Scope &&
               tokens[idx+2].type == TokenType.Identifier &&
               tokens[idx+3].type == TokenType.Less;
    }

    private bool startsGenericType() {
        return (peek().type == TokenType.Identifier &&
                peek().value in ctx.genericStructs &&
                tokens[idx+1].type == TokenType.Less) ||
               startsQualifiedGenericType();
    }

    private bool startsQualifiedKnownType() {
        if (idx + 3 >= tokens.length || peek().type != TokenType.Identifier ||
            tokens[idx+1].type != TokenType.Scope || tokens[idx+2].type != TokenType.Identifier) return false;
        string owner = peek().value;
        string member = tokens[idx+2].value;
        bool known = (member in ctx.structs && ctx.structOwner.get(member, "") == owner) ||
                     (member in ctx.enums && ctx.enumOwner.get(member, "") == owner);
        if (!known) return false;
        auto next = tokens[idx+3].type;
        return next == TokenType.Identifier || next == TokenType.LBracket || next == TokenType.Star;
    }

    private bool startsGlobal() {
        if (peek().type == TokenType.KwConst || peek().type == TokenType.KwAuto) return true;
        if (startsGenericType() || startsQualifiedKnownType()) return true;
        if (peek().type == TokenType.KwVoid && tokens[idx+1].type == TokenType.KwFunction) return true;
        if (!isTypeName(peek())) return false;
        if (peek().type != TokenType.Identifier && tokens[idx+1].type == TokenType.Identifier &&
            tokens[idx+2].type == TokenType.LParen) fail("Functions don't list a return type, just the name");
        return peek().type != TokenType.Identifier || tokens[idx+1].type != TokenType.LParen;
    }

    private void parseExtern() {
        string header = expect(TokenType.StringLiteral, "Expected a header such as \"math.h\"").value;
        string ret = match(TokenType.KwVoid) ? "void" : parseType();
        string name = expect(TokenType.Identifier, "Expected a function name").value;
        if (fullName(modName, name) in ctx.byName) fail("'" ~ name ~ "' is already an ACT function");
        expect(TokenType.LParen, "Expected '('");
        string[] types;
        if (peek().type != TokenType.RParen) {
            do {
                types ~= parseType();
                match(TokenType.Identifier);
            } while (match(TokenType.Comma));
        }
        expect(TokenType.RParen, "Expected ')'");
        expect(TokenType.Semicolon, "Expected ';'");
        ctx.externs[fullName(modName, name)] = ExternFn(ret, types);
        if (!mod.headers.canFind(header)) mod.headers ~= header;
    }

    private VarInfo lookup(string name) {
        if (auto v = name in variables) return *v;
        if (auto g = fullName(modName, name) in ctx.globals) return *g;
        return null;
    }

    private bool isConstTarget(ExprNode e) {
        if (auto v = cast(VarNode)e) return v.info.isConst;
        if (auto f = cast(FieldNode)e) return !f.arrow && isConstTarget(f.obj);
        if (auto i = cast(IndexNode)e) return isConstTarget(i.arr);
        return false;
    }

    private void parseImport() {
        string name = expect(TokenType.Identifier, "Expected a module name").value;
        if (name == "std") { hasStd = true; mod.hasStd = true; }
        else mod.imports ~= name;
        expect(TokenType.Semicolon, "Expected ';'");
    }

    private void parseEnum() {
        string name = expect(TokenType.Identifier, "Expected an enum name").value;
        if (name in ctx.structs || name in ctx.enums) fail("'" ~ name ~ "' already exists");
        auto def = new EnumDef();
        def.name = name;
        expect(TokenType.LBrace, "Expected '{'");
        long next = 0;
        while (!match(TokenType.RBrace)) {
            string m = expect(TokenType.Identifier, "Expected a member name").value;
            if (def.members.canFind(m)) fail("'" ~ m ~ "' is listed twice");
            if (match(TokenType.Assign)) {
                bool neg = match(TokenType.Minus);
                string digits = expect(TokenType.Number, "Expected a whole number").value;
                try next = to!long(digits); catch (Exception e) fail("That number isn't valid here");
                if (neg) next = -next;
            }
            def.members ~= m;
            def.values ~= next++;
            if (!match(TokenType.Comma)) {
                expect(TokenType.RBrace, "Expected ',' or '}'");
                break;
            }
        }
        if (def.members.length == 0) fail("An enum needs at least one member");
        match(TokenType.Semicolon);
        ctx.enums[name] = def;
        ctx.enumOwner[name] = modName;
        enumNames[name] = true;
        enumMembers[name] = def.members;
        mod.enums ~= def;
    }

    private void skipBraces() {
        expect(TokenType.LBrace, "Expected '{'");
        int depth = 1;
        while (depth > 0) {
            if (peek().type == TokenType.EOF) fail("Missing a closing '}'");
            if (peek().type == TokenType.LBrace) depth++;
            if (peek().type == TokenType.RBrace) depth--;
            consume();
        }
    }

    private string[] parseTypeParams() {
        expect(TokenType.Less, "Expected '<'");
        string[] names;
        do { names ~= expect(TokenType.Identifier, "Expected a type parameter name").value; } while (match(TokenType.Comma));
        expect(TokenType.Greater, "Expected '>'");
        return names;
    }

    private void expectGreater() {
        if (peek().type == TokenType.Shr) {
            auto line = peek().line;
            tokens = tokens[0 .. idx] ~ [Token(TokenType.Greater, ">", line), Token(TokenType.Greater, ">", line)] ~ tokens[idx + 1 .. $];
        }
        expect(TokenType.Greater, "Expected '>'");
    }

    private string[] parseTypeArgs() {
        expect(TokenType.Less, "Expected '<'");
        string[] args;
        do { args ~= parseType(); } while (match(TokenType.Comma));
        expectGreater();
        return args;
    }

    private void parseStruct(bool isUnion) {
        string name = expect(TokenType.Identifier, "Expected a struct name").value;
        if (name in ctx.structs || name in ctx.enums || name in ctx.genericStructs && peek().type != TokenType.Less) fail("'" ~ name ~ "' already exists");
        if (peek().type == TokenType.Less) {
            auto g = new GenericStruct();
            g.name = name;
            g.mod = modName;
            g.isUnion = isUnion;
            g.tparams = parseTypeParams();
            g.start = idx;
            g.tokens = tokens;
            skipBraces();
            match(TokenType.Semicolon);
            ctx.genericStructs[name] = g;
            return;
        }
        parseStructBody(name, isUnion, false);
    }

    private void parseStructBody(string name, bool isUnion, bool isInstance) {
        auto def = new StructDef(name, isUnion);
        def.isInstance = isInstance;
        ctx.structs[name] = def;
        ctx.structOwner[name] = modName;
        structDefs[name] = def;
        size_t[] methodStarts;
        expect(TokenType.LBrace, "Expected '{'");
        while (!match(TokenType.RBrace)) {
            if (peek().type == TokenType.Identifier && tokens[idx+1].type == TokenType.LParen &&
                peek().value !in ctx.structs && peek().value !in ctx.enums) {
                methodStarts ~= idx;
                skipMethod();
                continue;
            }
            string type = parseType();
            if (type == name) fail("It can't contain itself directly (use " ~ name ~ "* instead)");
            string field = expect(TokenType.Identifier, "Expected a field name").value;
            if (def.fields.canFind(field)) fail("Field '" ~ field ~ "' already exists... :(");
            expect(TokenType.Semicolon, "Expected ';'");
            def.fields ~= field;
            def.types ~= type;
        }
        if (def.fields.length == 0) fail("A struct needs at least one field, come on.");
        match(TokenType.Semicolon);
        mod.structs ~= def;
        auto after = idx;
        foreach (start; methodStarts) {
            idx = start;
            methodOf = name;
            mod.functions ~= parseFunctionDef();
            methodOf = "";
        }
        idx = after;
    }

    private Parser subParser(string defMod, Token[] toks) {
        auto sp = new Parser(toks, defMod, ctx);
        sp.mod = new Module();
        sp.mod.name = defMod;
        if (auto m = defMod in ctx.modules) {
            sp.mod.imports = (*m).imports.dup;
            sp.hasStd = (*m).hasStd;
            sp.mod.hasStd = (*m).hasStd;
        }
        sp.fileName = fileName;
        return sp;
    }

    private void mergeInst(string key) {
        auto r = key in ctx.instResults;
        if (!r || !(*r).done) return;
        string rk = modName ~ "|" ~ key;
        if (rk in ctx.merged) return;
        ctx.merged[rk] = true;
        foreach (s; (*r).structs) {
            bool have = false;
            foreach (t; mod.structs) if (t is s) have = true;
            if (!have) mod.structs ~= s;
        }
        foreach (f; (*r).fns) {
            bool have = false;
            foreach (g; mod.functions) if (g is f) have = true;
            if (!have) mod.functions ~= f;
        }
    }

    private string instantiateStruct(string name, string[] args) {
        auto g = ctx.genericStructs[name];
        if (args.length != g.tparams.length) fail(name ~ " acutally takes " ~ to!string(g.tparams.length) ~ " types of argument(s)");
        string[] parts;
        foreach (a; args) parts ~= sanitize(a);
        string inst = name ~ "_" ~ parts.join("_");
        if (inst !in ctx.instResults) {
            if (ctx.instDepth > 40) fail("Generic types are nested wayyyy too deeply.");
            ctx.instDepth++;
            auto res = new InstResult();
            ctx.instResults[inst] = res;
            auto info = new InstInfo();
            info.base = name;
            info.args = args;
            ctx.instOf[inst] = info;
            typeDisplay[inst] = name ~ "<" ~ args.join(", ") ~ ">";
            auto sp = subParser(g.mod, g.tokens);
            sp.idx = g.start;
            foreach (i, t; g.tparams) sp.typeBindings[t] = args[i];
            sp.parseStructBody(inst, g.isUnion, true);
            res.structs = sp.mod.structs;
            res.fns = sp.mod.functions;
            foreach (f; res.fns) f.isStatic = true;
            res.done = true;
            ctx.instDepth--;
        }
        mergeInst(inst);
        return inst;
    }

    private void registerGenericFn() {
        auto g = new GenericFn();
        g.start = idx;
        g.tokens = tokens;
        g.mod = modName;
        g.name = consume().value;
        g.tparams = parseTypeParams();
        expect(TokenType.LParen, "Expected '('");
        foreach (t; g.tparams) typeBindings[t] = t;
        patternMode = true;
        if (peek().type != TokenType.RParen) {
            do {
                g.patterns ~= parseType();
                expect(TokenType.Identifier, "Expected parameter name");
                if (peek().type == TokenType.Assign) fail("Generic functions can't have default values yet");
            } while (match(TokenType.Comma));
        }
        expect(TokenType.RParen, "Expected ')'");
        typeBindings = null;
        patternMode = false;
        skipBraces();
        string key = fullName(modName, g.name);
        if (key in ctx.byName) fail("'" ~ g.name ~ "' already exists as a normal function");
        ctx.genericFns[key] = g;
    }

    private string instantiateFunction(GenericFn g, string[] targs) {
        string iname = g.name ~ "<" ~ targs.join(",") ~ ">";
        string key = fullName(g.mod, iname);
        if (key !in ctx.instResults) {
            if (ctx.instDepth > 40) fail("Generic functions are nested too deeply");
            ctx.instDepth++;
            auto res = new InstResult();
            ctx.instResults[key] = res;
            auto sp = subParser(g.mod, g.tokens);
            sp.idx = g.start;
            foreach (i, t; g.tparams) sp.typeBindings[t] = targs[i];
            sp.instName = iname;
            auto fn = sp.parseFunctionDef();
            res.structs = sp.mod.structs;
            res.fns = sp.mod.functions ~ fn;
            foreach (f; res.fns) f.isStatic = true;
            res.done = true;
            ctx.instDepth--;
        }
        mergeInst(key);
        return iname;
    }

    private bool unify(string pat, string actual, ref string[string] bind, string[] tparams) {
        if (tparams.canFind(pat)) {
            if (pat in bind) {
                if (bind[pat] == actual) return true;
                if (isNumeric(bind[pat]) && isNumeric(actual)) { bind[pat] = arith(bind[pat], actual); return true; }
                return false;
            }
            bind[pat] = actual;
            return true;
        }
        if (pat.endsWith("[]") && actual.endsWith("[]")) return unify(pat[0 .. $-2], actual[0 .. $-2], bind, tparams);
        if (pat.endsWith("*") && actual.endsWith("*")) return unify(pat[0 .. $-1], actual[0 .. $-1], bind, tparams);
        auto lt = pat.indexOf('<');
        if (lt > 0 && pat.endsWith(">")) {
            auto info = actual in ctx.instOf;
            if (!info || (*info).base != pat[0 .. lt]) return false;
            string inside = pat[lt + 1 .. $-1];
            string[] parts;
            int depth = 0;
            size_t from = 0;
            foreach (i, c; inside) {
                if (c == '<' || c == '(') depth++;
                else if (c == '>' || c == ')') depth--;
                else if (c == ',' && depth == 0) { parts ~= inside[from .. i]; from = i + 1; }
            }
            parts ~= inside[from .. $];
            if (parts.length != (*info).args.length) return false;
            foreach (i, p; parts) if (!unify(p, (*info).args[i], bind, tparams)) return false;
        }
        return true;
    }

    private void skipMethod() {
        consume();
        expect(TokenType.LParen, "Expected '('");
        int depth = 1;
        while (depth > 0) {
            if (peek().type == TokenType.EOF) fail("A method is missing its ')'");
            if (peek().type == TokenType.LParen) depth++;
            if (peek().type == TokenType.RParen) depth--;
            consume();
        }
        expect(TokenType.LBrace, "A method needs a body in braces");
        depth = 1;
        while (depth > 0) {
            if (peek().type == TokenType.EOF) fail("A method is missing its '}'");
            if (peek().type == TokenType.LBrace) depth++;
            if (peek().type == TokenType.RBrace) depth--;
            consume();
        }
    }

    private VarInfo declare(string name, string type) {
        if (name in variables) fail("'" ~ name ~ "' already exists");
        auto info = new VarInfo(type);
        info.tryLevel = tryDepth;
        variables[name] = info;
        return info;
    }

    private bool isTypeName(Token t) {
        if (t.type == TokenType.KwInt || t.type == TokenType.KwFloat || t.type == TokenType.KwBool ||
            t.type == TokenType.KwString || t.type == TokenType.KwChar || t.type == TokenType.KwByte ||
            t.type == TokenType.KwLong || t.type == TokenType.KwUint || t.type == TokenType.KwUlong)
            return true;
        if (t.type != TokenType.Identifier) return false;
        if (t.value in typeBindings) return true;
        if (auto owner = t.value in ctx.structOwner) return *owner == modName;
        if (auto owner = t.value in ctx.enumOwner) return *owner == modName;
        return false;
    }

    private bool startsQualifiedType() {
        return idx + 2 < tokens.length && peek().type == TokenType.Identifier &&
               tokens[idx+1].type == TokenType.Scope && tokens[idx+2].type == TokenType.Identifier;
    }

    private string parseType() {
        string type;
        if (peek().type == TokenType.KwVoid && tokens[idx+1].type == TokenType.KwFunction) {
            type = consume().value;
        } else {
            if (startsQualifiedType()) {
                string owner = consume().value;
                expect(TokenType.Scope, "Expected '::' in qualified type");
                string member = expect(TokenType.Identifier, "Expected a type name after '::'").value;
                if (!mod.imports.canFind(owner)) fail("Add 'import " ~ owner ~ ";' first");
                if (member in ctx.genericStructs && ctx.genericStructs[member].mod == owner && peek().type == TokenType.Less) {
                    auto targs = parseTypeArgs();
                    type = patternMode ? member ~ "<" ~ targs.join(",") ~ ">" : instantiateStruct(member, targs);
                } else if (member in ctx.structs && ctx.structOwner.get(member, "") == owner) {
                    type = member;
                } else if (member in ctx.enums && ctx.enumOwner.get(member, "") == owner) {
                    type = member;
                } else {
                    fail("'" ~ owner ~ "' has no type '" ~ member ~ "'");
                }
            } else if (peek().type == TokenType.Identifier && peek().value in ctx.genericStructs && tokens[idx+1].type == TokenType.Less) {
                string gname = consume().value;
                auto targs = parseTypeArgs();
                type = patternMode ? gname ~ "<" ~ targs.join(",") ~ ">" : instantiateStruct(gname, targs);
            } else {
                if (!isTypeName(peek())) fail("Expected a type");
                string word = consume().value;
                type = (word in typeBindings) ? typeBindings[word] : word;
            }
            while (true) {
                if (peek().type == TokenType.LBracket && tokens[idx+1].type == TokenType.RBracket) { idx += 2; type ~= "[]"; }
                else if (match(TokenType.Star)) type ~= "*";
                else break;
            }
        }
        if (match(TokenType.KwFunction)) {
            expect(TokenType.LParen, "Expected '('");
            string[] ps;
            if (peek().type != TokenType.RParen) {
                do {
                    ps ~= parseType();
                    match(TokenType.Identifier);
                } while (match(TokenType.Comma));
            }
            expect(TokenType.RParen, "Expected ')'");
            type = type ~ " function(" ~ ps.join(",") ~ ")";
        }
        return type;
    }

    private string fnCName(string m, string name, string[] types) {
        string base = "u_" ~ (m.length ? m ~ "__" : "") ~ sanitize(name);
        if (types.length == 0) return base ~ "__v";
        string[] parts;
        foreach (t; types) parts ~= sanitize(t);
        return base ~ "__" ~ parts.join("_");
    }

    private FunctionDefNode parseFunctionDef() {
        string name, opSym;
        if (match(TokenType.KwOperator)) {
            auto t = peek().type;
            if (t != TokenType.Plus && t != TokenType.Minus && t != TokenType.Star && t != TokenType.Slash &&
                t != TokenType.KwMod && t != TokenType.EqualEqual && t != TokenType.NotEqual &&
                t != TokenType.Less && t != TokenType.Greater && t != TokenType.LessEqual &&
                t != TokenType.GreaterEqual && t != TokenType.Tilde) fail("That operator can't be defined");
            opSym = consume().value;
            name = "operator" ~ opSym;
        } else {
            name = expect(TokenType.Identifier, "Expected function name").value;
            if (instName.length) {
                expect(TokenType.Less, "Expected '<'");
                while (peek().type != TokenType.Greater && peek().type != TokenType.EOF) consume();
                expect(TokenType.Greater, "Expected '>'");
                name = instName;
                instName = "";
            }
        }
        if (name == "main" && modName.length) fail("A module can't have its own main()");
        currentFn = fullName(modName, name);
        variables.clear();
        frames = null;
        tryDepth = 0;
        expect(TokenType.LParen, "Expected '('");
        string[] params, types;
        ExprNode[] defaults;
        VarInfo[] infos;
        if (methodOf.length) {
            infos ~= declare("this", methodOf ~ "*");
            params ~= "this";
            types ~= methodOf ~ "*";
        }
        if (peek().type != TokenType.RParen) {
            do {
                string type = parseType();
                string p = expect(TokenType.Identifier, "Expected parameter name").value;
                infos ~= declare(p, type);
                params ~= p;
                types ~= type;
                if (match(TokenType.Assign)) {
                    auto saved = variables;
                    variables = null;
                    auto d = parseExpression();
                    variables = saved;
                    defaults ~= coerce(d, type);
                } else if (defaults.length) {
                    fail("A parameter after one with a default value needs a default too");
                }
            } while (match(TokenType.Comma));
        }
        expect(TokenType.RParen, "Expected ')'");
        if (name == "main" && params.length > 0 && types != ["string[]"]) fail("main() can only take (string[] args)");
        if (opSym.length) {
            if (defaults.length) fail("Operators can't have default values");
            bool unary = opSym == "-" && types.length == 1;
            if (types.length != 2 && !unary) fail("operator" ~ opSym ~ " takes two values" ~ (opSym == "-" ? " (or one, for negation)" : ""));
            bool own = false;
            foreach (t; types) if (isStruct(t)) own = true;
            if (!own) fail("An operator needs at least one struct or union value");
            currentFn = opKey(opSym, types);
            if (currentFn in opsDefined) fail("That operator is already defined for these types");
            opsDefined[currentFn] = true;
            ctx.opOwner[currentFn] = modName;
        } else if (name != "main") {
            string base = fullName(modName, name);
            currentFn = base ~ "(" ~ types.join(",") ~ ")";
            if (currentFn in opsDefined) fail("This function is already defined with the same parameter types");
            opsDefined[currentFn] = true;
            ctx.cnames[currentFn] = fnCName(modName, name, types);
            auto list = base in ctx.byName;
            if (!list) ctx.byName[base] = [currentFn];
            else if (!(*list).canFind(currentFn)) *list ~= currentFn;
        }
        ctx.paramTypes[currentFn] = types;
        if (defaults.length) ctx.defaults[currentFn] = defaults;
        auto body = parseBlock();
        string ret = currentFn == "main" ? "int" : ctx.returnTypes.get(currentFn, "");
        if (ret == "") ret = hasValueReturn(currentFn) ? "?" : "void";
        if (currentFn != "main") ctx.returnTypes[currentFn] = ret;
        if (ctx.finalPass && (ret == "?" || ret == "null")) fail("Can't work out what '" ~ name ~ "' returns");
        string emitted = opSym.length ? opCName(opSym, types) : (currentFn == "main" ? "main" : ctx.cnames[currentFn]);
        auto fn = new FunctionDefNode(emitted, ret, params, types, body);
        fn.infos = infos;
        return fn;
    }

    private string opKey(string sym, string[] types) { return "operator" ~ sym ~ "(" ~ types.join(",") ~ ")"; }

    private string opCName(string sym, string[] types) {
        string[string] names = ["+": "add", "-": "sub", "*": "mul", "/": "div", "mod": "mod", "==": "eq",
                                "!=": "ne", "<": "lt", ">": "gt", "<=": "le", ">=": "ge", "~": "cat"];
        string n = (sym == "-" && types.length == 1) ? "neg" : names[sym];
        string res = "u_op_" ~ n;
        foreach (t; types) res ~= "__" ~ t.replace("[]", "Arr").replace("*", "Ptr");
        return res;
    }

    private string findOp(string sym, string[] types) {
        string key = opKey(sym, types);
        if (key in ctx.paramTypes) return key;
        string[] floats;
        foreach (t; types) floats ~= t == "int" ? "float" : t;
        key = opKey(sym, floats);
        return key in ctx.paramTypes ? key : "";
    }

    private ExprNode overloaded(string sym, ExprNode[] args) {
        string[] types;
        foreach (a; args) types ~= a.type;
        if (types.canFind("?")) return new LiteralNode("0", "?");
        string key = findOp(sym, types);
        if (!key.length) {
            if (!ctx.finalPass) return new LiteralNode("0", "?");
            fail("No operator" ~ sym ~ " for " ~ types.join(" and "));
        }
        string owner = ctx.opOwner[key];
        if (owner.length && owner != modName && !mod.imports.canFind(owner)) fail("Add 'import " ~ owner ~ ";' to use that operator");
        auto wanted = ctx.paramTypes[key];
        foreach (i, ref a; args) a = coerce(a, wanted[i]);
        string ret = ctx.returnTypes.get(key, "?");
        return new CallNode(opCName(sym, wanted), args, ret == "null" ? "?" : ret);
    }

    private bool hasValueReturn(string name) { return (name in ctx.valueReturns) !is null; }

    private void addReturn(string type) {
        if (currentFn == "main") {
            if (type != "int" && type != "?") fail("main() can only return an int");
            return;
        }
        ctx.valueReturns[currentFn] = true;
        if (type == "?") return;
        string old = ctx.returnTypes.get(currentFn, "?");
        if (type == "null") {
            if (old == "?") ctx.returnTypes[currentFn] = "null";
            else if (old != "null" && !isPointer(old)) fail("Can't return null from a function that returns " ~ old);
            return;
        }
        if (old == "null" && isPointer(type)) old = "?";
        if (old == "?" || (old == "int" && type == "float")) ctx.returnTypes[currentFn] = type;
        else if (old != type && !(old == "float" && type == "int"))
            fail("This function returns both " ~ old ~ " and " ~ type);
    }

    private ExprNode intLike(ExprNode e) {
        if (isIntegral(e.type) || e.type == "?") return e;
        fail("Expected a whole number but got " ~ e.type);
        assert(0);
    }

    private ExprNode coerce(ExprNode e, string want) {
        if (e.type == want || e.type == "?" || want == "?") return e;
        if (isFunc(e.type) && isFunc(want) && sameFunc(e.type, want)) return e;
        if (e.type == "null" && isPointer(want)) return e;
        if (isNumeric(want) && isNumeric(e.type)) {
            if (auto lit = cast(LiteralNode)e) {
                if (lit.isInt && isIntegral(want)) {
                    ulong v = lit.uval;
                    bool fits;
                    switch (want) {
                        case "byte": fits = v <= 255; break;
                        case "char": fits = v <= 127; break;
                        case "int": fits = v <= int.max; break;
                        case "uint": fits = v <= uint.max; break;
                        case "long": fits = v <= long.max; break;
                        default: fits = true;
                    }
                    if (!fits) fail("The number " ~ to!string(v) ~ " doesn't fit in a " ~ want);
                    string suffix = want == "uint" ? "U" : want == "long" ? "LL" : want == "ulong" ? "ULL" : "";
                    auto n = new LiteralNode(to!string(v) ~ suffix, want);
                    n.isInt = true;
                    n.uval = v;
                    return n;
                }
            }
            if (canWiden(e.type, want)) return e;
            fail("Can't fit a " ~ e.type ~ " into a " ~ want ~ " automatically; write " ~ want ~ "(...) to convert it");
        }
        if (auto arr = cast(ArrayNode)e) {
            if (isArray(want) && isArray(arr.type == "?" ? want : arr.type)) {
                foreach (ref el; arr.elems) el = coerce(el, elemType(want));
                arr.type = want;
                return arr;
            }
            if (isArray(want) && arr.elems.length == 0) {
                arr.type = want;
                return arr;
            }
        }
        fail("Expected " ~ want ~ " but got " ~ (e.type == "[]" ? "an empty array" : e.type));
        assert(0);
    }

    private ASTNode[] parseBlock(bool isLoop = false, bool isSwitch = false, ASTNode[] initial = null) {
        expect(TokenType.LBrace, "Expected '{'");
        auto outer = variables.dup;
        frames ~= Frame(initial, isLoop, isSwitch);
        ASTNode[] body;
        while (peek().type != TokenType.RBrace && peek().type != TokenType.EOF)
            body ~= parseStatement();
        expect(TokenType.RBrace, "Expected '}'");
        auto done = frames[$-1];
        frames = frames[0 .. $-1];
        foreach_reverse (d; done.defers) body ~= d;
        variables = outer;
        return body;
    }

    private ASTNode[] unwindTo(bool forContinue, bool all) {
        ASTNode[] list;
        for (long i = cast(long)frames.length - 1; i >= 0; i--) {
            foreach_reverse (d; frames[cast(size_t) i].defers) list ~= d;
            if (all) continue;
            if (forContinue ? frames[cast(size_t) i].isLoop : (frames[cast(size_t) i].isLoop || frames[cast(size_t) i].isSwitch)) return list;
        }
        if (!all) fail(forContinue ? "'continue' needs a loop around it" : "'break' needs a loop or switch around it");
        return list;
    }

    private VarInfo rootVar(ExprNode e) {
        if (auto v = cast(VarNode)e) return v.info;
        if (auto f = cast(FieldNode)e) return f.arrow ? null : rootVar(f.obj);
        return null;
    }

    private void markAssigned(ExprNode target) {
        auto info = rootVar(target);
        if (info && !info.isGlobal && info.tryLevel < tryDepth) info.volatileVar = true;
    }

    private ASTNode parseTry() {
        int id = ++tmpCounter;
        string t = "act_t" ~ to!string(id);
        tryDepth++;
        auto body = parseBlock(false, false, [new LiteralNode("act_try_top = " ~ t ~ ".prev;", "void")]);
        tryDepth--;
        expect(TokenType.KwCatch, "A try needs a catch after it");
        expect(TokenType.LParen, "Expected '('");
        string en = expect(TokenType.Identifier, "Expected a name for the error message").value;
        expect(TokenType.RParen, "Expected ')'");
        auto outer = variables.dup;
        auto info = declare(en, "string");
        auto handler = parseBlock();
        variables = outer;
        return new TryNode(id, body, en, info, handler);
    }

    private ASTNode parseScope() {
        expect(TokenType.LParen, "Expected '('");
        string what = expect(TokenType.Identifier, "Expected 'exit'").value;
        if (what != "exit") fail("Only scope(exit) exists");
        expect(TokenType.RParen, "Expected ')'");
        if (frames.length == 0) fail("scope(exit) belongs inside a function");
        ASTNode stmt = peek().type == TokenType.LBrace ? new BlockNode(parseBlock()) : parseStatement();
        frames[$-1].defers ~= stmt;
        return new EmptyNode();
    }

    private ASTNode parseStatement() {
        if (match(TokenType.KwIf)) return parseIf();
        if (match(TokenType.KwWhile)) {
            auto cond = parseCondition();
            return new WhileNode(cond, parseBlock(true));
        }
        if (match(TokenType.KwForeach)) return parseForeach();
        if (match(TokenType.KwFor)) return parseFor();
        if (match(TokenType.KwSwitch)) return parseSwitch();
        if (match(TokenType.KwTry)) return parseTry();
        if (match(TokenType.KwScope)) return parseScope();

        ASTNode node;
        if (match(TokenType.KwReturn)) {
            ExprNode e = null;
            if (peek().type != TokenType.Semicolon) {
                e = parseExpression();
                if (e.type == "void" || e.type == "[]") fail("Can't return that");
                addReturn(e.type);
            } else if (currentFn == "main") {
                e = new LiteralNode("0", "int");
            } else if (hasValueReturn(currentFn)) {
                fail("This function needs to return a value");
            }
            node = new ReturnNode(e, unwindTo(false, true));
        } else if (match(TokenType.KwFree)) {
            expect(TokenType.LParen, "Expected '('");
            auto target = parseExpression();
            expect(TokenType.RParen, "Expected ')'");
            if (!isLvalue(target)) fail("free() needs a variable");
            if (!isArray(target.type) && !isPointer(target.type) && target.type != "?")
                fail("free() works on arrays and pointers (strings are cleaned up for you)");
            if (isConstTarget(target)) fail("Can't change a const");
            if (isFixedVar(target)) fail("Can't free a fixed-size array");
            markAssigned(target);
            node = new FreeNode(target);
        } else if (match(TokenType.KwBreak)) {
            node = new JumpNode(unwindTo(false, false), "break");
        } else if (match(TokenType.KwContinue)) {
            node = new JumpNode(unwindTo(true, false), "continue");
        } else if (match(TokenType.KwThrow)) {
            node = new ThrowNode(coerce(parseExpression(), "string"));
        } else if (match(TokenType.KwAssert)) {
            size_t line = tokens[idx-1].line;
            expect(TokenType.LParen, "Expected '('");
            auto cond = parseExpression();
            if (!isTruthy(cond.type)) fail("assert needs a true/false condition");
            ExprNode msg = null;
            if (match(TokenType.Comma)) msg = coerce(parseExpression(), "string");
            expect(TokenType.RParen, "Expected ')'");
            node = new AssertNode(cond, msg, fileName, line);
        } else if (startsDecl()) {
            node = parseDecl();
        } else if (peek().value == "std" && tokens[idx+2].value == "io") {
            node = parseStream();
        } else {
            node = parseSimple();
        }
        expect(TokenType.Semicolon, "Expected ';'");
        return node;
    }

    private bool startsDecl() {
        if (peek().type == TokenType.KwAuto || peek().type == TokenType.KwConst) return true;
        if (startsGenericType() || startsQualifiedKnownType()) return true;
        if (peek().type == TokenType.KwVoid && tokens[idx+1].type == TokenType.KwFunction) return true;
        if (!isTypeName(peek())) return false;
        if (peek().type != TokenType.Identifier) return true;
        auto next = tokens[idx+1].type;
        return next == TokenType.Identifier || next == TokenType.LBracket || next == TokenType.Star;
    }

    private void box(ExprNode e) {
        if (auto v = cast(VarNode)e) {
            if (v.info.loop) fail("Copy a loop variable into another variable before using '&'");
            if (v.info.isConst) fail("Can't take the address of a const");
            if (!v.info.isGlobal) v.info.boxed = true;
        } else if (auto f = cast(FieldNode)e) {
            if (!f.arrow) box(f.obj);
        }
    }

    private bool isLvalue(ExprNode e) {
        if (auto f = cast(FieldNode)e) return f.arrow || isLvalue(f.obj);
        if (auto u = cast(UnaryOpNode)e) return u.op == "*";
        return cast(VarNode)e || cast(IndexNode)e;
    }

    private bool isFixedVar(ExprNode e) {
        auto v = cast(VarNode)e;
        return v !is null && v.info.fixed;
    }

    private string parseDeclType(ref ExprNode size) {
        bool genericType = startsGenericType();
        if (!isTypeName(peek()) && !genericType && !startsQualifiedKnownType()) fail("Expected a type");
        if (tokens[idx+1].type == TokenType.LBracket && tokens[idx+2].type != TokenType.RBracket) {
            string base = consume().value;
            consume();
            size = intLike(parseExpression());
            expect(TokenType.RBracket, "Expected ']'");
            return base ~ "[]";
        }
        return parseType();
    }

    private ASTNode parseDecl(bool global = false) {
        bool isConst = match(TokenType.KwConst);
        ExprNode size;
        string type = match(TokenType.KwAuto) ? "auto" : parseDeclType(size);
        string name = expect(TokenType.Identifier, "Expected variable name").value;
        ExprNode expr;
        if (size) {
            if (match(TokenType.Assign)) {
                expr = parseExpression();
                auto list = cast(ArrayNode)expr;
                auto count = cast(LiteralNode)size;
                if (!list || !count || count.code != to!string(list.elems.length))
                    fail("A fixed-size array needs a list with exactly that many items");
            } else {
                expr = new ArrayNewNode(type, size, defaultValue(elemType(type)));
            }
        } else if (peek().type == TokenType.Semicolon) {
            if (type == "auto" || isConst) fail("'" ~ name ~ "' needs a starting value");
            expr = defaultValue(type);
        } else {
            expect(TokenType.Assign, "Expected '=' or ';'");
            expr = parseExpression();
        }
        if (type != "auto") {
            expr = coerce(expr, type);
            if (expr.type != type) expr = new LiteralNode("(" ~ cType(type) ~ ")(" ~ expr.toC() ~ ")", type);
        }
        if (expr.type == "void" || expr.type == "[]" || expr.type == "null") fail("Can't tell what type '" ~ name ~ "' should be");
        VarInfo info;
        if (global) {
            string key = fullName(modName, name);
            if (key in ctx.globals) fail("'" ~ name ~ "' already exists");
            info = new VarInfo(expr.type);
            info.isGlobal = true;
            info.cname = "g_" ~ (modName.length ? modName ~ "__" : "") ~ name;
            ctx.globals[key] = info;
        } else {
            info = declare(name, expr.type);
        }
        info.isConst = isConst;
        info.fixed = size !is null;
        if (auto lit = cast(LiteralNode)expr)
            if (isConst && lit.type == "int") info.literal = lit.code;
        return new DeclNode(name, expr, info);
    }

    private ExprNode defaultValue(string type) {
        if (isArray(type)) return new ArrayNode([], type);
        if (type == "string") return new LiteralNode("\"\"", type);
        if (!isStruct(type)) return new LiteralNode("0", type);
        auto def = ctx.structs[type];
        if (def.isUnion) return new LiteralNode("((" ~ cType(type) ~ "){0})", type);
        ExprNode[] args;
        foreach (t; def.types) args ~= defaultValue(t);
        return new StructLitNode(type, args);
    }

    private bool printable(string t, int depth = 0) {
        if (depth > 8 || t == "void" || t == "null" || isFunc(t)) return false;
        if (isArray(t)) return printable(elemType(t), depth + 1);
        if (isStruct(t)) {
            auto d = ctx.structs[t];
            if (d.isUnion) return false;
            foreach (ft; d.types) if (!printable(ft, depth + 1)) return false;
        }
        return true;
    }

    private ASTNode parseStream() {
        if (!hasStd) fail("Add 'import std;' before using std::io");
        consume();
        expect(TokenType.Scope, "Expected '::'");
        if (peek().value != "io") fail("Expected 'std::io'");
        consume();
        if (match(TokenType.Shr)) {
            auto target = parsePostfix();
            if (!isLvalue(target)) fail("Can only read into a variable");
            if (isConstTarget(target)) fail("Can't change a const");
            markAssigned(target);
            if (target.type != "int" && target.type != "long" && target.type != "float" && target.type != "string")
                fail("Can only read an int, long, float or string");
            return new InputNode(target);
        }
        expect(TokenType.Shl, "Expected '<<' or '>>'");
        ExprNode[] parts;
        do {
            auto e = parseExpression();
            if (!printable(e.type)) fail("Can't print a " ~ e.type);
            parts ~= e;
        } while (match(TokenType.Shl));
        return new PrintNode(parts);
    }

    private ASTNode parseStreamCall() {
        string owner = "", name = consume().value;
        if (match(TokenType.Scope)) {
            owner = name;
            name = expect(TokenType.Identifier, "Expected a function name").value;
        }
        expect(TokenType.Shl, "Expected '<<'");
        ExprNode[] args;
        do { args ~= parseExpression(); } while (match(TokenType.Shl));
        if (owner == "std") {
            if (!hasStd) fail("Add 'import std;' before using std::" ~ name);
            return new RawNode(finishStdCall(name, args));
        }
        if (owner.length && !mod.imports.canFind(owner)) fail("Add 'import " ~ owner ~ ";' first");
        return new RawNode(finishCall(owner, name, args));
    }

    private bool startsStreamCall() {
        if (peek().type != TokenType.Identifier) return false;
        if (tokens[idx+1].type == TokenType.Shl) return lookup(peek().value) is null;
        return tokens[idx+1].type == TokenType.Scope && tokens[idx+2].type == TokenType.Identifier &&
               tokens[idx+3].type == TokenType.Shl;
    }

    private ASTNode parseSimple() {
        if (startsStreamCall()) return parseStreamCall();
        auto first = peek().type;
        if (first != TokenType.Identifier && first != TokenType.Star && first != TokenType.LParen) fail("Expected a statement");
        auto target = parseUnary();
        if ((cast(CallNode)target || cast(ScanfNode)target) && peek().type == TokenType.Semicolon) return new RawNode(target);
        if (!isLvalue(target)) fail("Can't assign to that");
        if (isConstTarget(target)) fail("Can't change a const");
        markAssigned(target);
        string type = target.type;
        bool number = isNumeric(type) || type == "?";
        if (match(TokenType.PlusPlus) || match(TokenType.MinusMinus)) {
            if (!number) fail("Only a number can use ++ or --");
            string op = tokens[idx-1].type == TokenType.PlusPlus ? "+=" : "-=";
            return new AssignNode(target, op, new LiteralNode("1", "int"));
        }
        TokenType t = peek().type;
        if (t != TokenType.Assign && t != TokenType.PlusAssign && t != TokenType.MinusAssign &&
            t != TokenType.StarAssign && t != TokenType.SlashAssign && t != TokenType.TildeAssign &&
            t != TokenType.AmpAssign && t != TokenType.PipeAssign && t != TokenType.CaretAssign) fail("Expected '='");
        string op = consume().value;
        auto expr = parseExpression();
        if (isFixedVar(target) && op == "~=") fail("A fixed-size array can't grow");
        if (isFixedVar(target) && op == "=") fail("Can't replace a fixed-size array; change its items instead");
        if (op != "=" && isStruct(type)) {
            string sym = op == "~=" ? "~" : op[0 .. $-1];
            return new AssignNode(target, "=", overloaded(sym, [target, expr]));
        }
        if (op == "~=") {
            if (isArray(type)) expr = coerce(expr, elemType(type));
            else if (type == "string") expr = coerce(expr, "string");
            else fail("'~=' needs an array or a string");
        } else {
            if (op != "=" && !number) fail("Maths needs a number");
            if ((op == "&=" || op == "|=" || op == "^=") && !isIntegral(type) && type != "?") fail("'" ~ op ~ "' needs whole numbers");
            expr = coerce(expr, type);
        }
        return new AssignNode(target, op, expr);
    }

    private ASTNode parseFor() {
        expect(TokenType.LParen, "Expected '('");
        auto outer = variables.dup;
        ASTNode init, step;
        ExprNode cond;
        if (peek().type != TokenType.Semicolon) init = startsDecl() ? parseDecl() : parseSimple();
        expect(TokenType.Semicolon, "Expected ';'");
        if (auto decl = cast(DeclNode)init) decl.info.loop = true;
        if (peek().type != TokenType.Semicolon) {
            cond = parseExpression();
            if (!isTruthy(cond.type)) fail("A condition must be true or false");
        }
        expect(TokenType.Semicolon, "Expected ';'");
        if (peek().type != TokenType.RParen) step = parseSimple();
        expect(TokenType.RParen, "Expected ')'");
        auto body = parseBlock(true);
        variables = outer;
        return new ForNode(init, cond, step, body);
    }

    private string parseCaseValue() {
        string sign = match(TokenType.Minus) ? "-" : "";
        if (peek().type == TokenType.Number && !peek().value.canFind('.')) return sign ~ consume().value;
        if (peek().type == TokenType.CharLiteral) return "'" ~ consume().value ~ "'";
        if (idx + 3 < tokens.length && peek().type == TokenType.Identifier && tokens[idx+1].type == TokenType.Scope &&
            tokens[idx+2].type == TokenType.Identifier && tokens[idx+3].type == TokenType.Dot &&
            tokens[idx+2].value in ctx.enums && ctx.enumOwner.get(tokens[idx+2].value, "") == peek().value) {
            string owner = consume().value;
            consume();
            string en = consume().value;
            consume();
            string member = expect(TokenType.Identifier, "Expected an enum member").value;
            if (!mod.imports.canFind(owner)) fail("Add 'import " ~ owner ~ ";' first");
            if (!ctx.enums[en].members.canFind(member)) fail(en ~ " has no member '" ~ member ~ "'");
            return "e_" ~ en ~ "_" ~ member;
        }
        if (peek().type == TokenType.Identifier && peek().value in ctx.enums && tokens[idx+1].type == TokenType.Dot) {
            string en = consume().value;
            consume();
            string member = expect(TokenType.Identifier, "Expected an enum member").value;
            if (!ctx.enums[en].members.canFind(member)) fail(en ~ " has no member '" ~ member ~ "'");
            return "e_" ~ en ~ "_" ~ member;
        }
        if (peek().type == TokenType.Identifier) {
            auto info = lookup(peek().value);
            if (info && info.literal.length) { consume(); return sign ~ info.literal; }
        }
        fail("A case needs a whole number or a const int");
        assert(0);
    }

    private ASTNode parseSwitch() {
        expect(TokenType.LParen, "Expected '('");
        auto value = parseExpression();
        if (!isEnum(value.type) && !isIntegral(value.type) && value.type != "?") fail("switch needs a whole number or an enum");
        expect(TokenType.RParen, "Expected ')'");
        expect(TokenType.LBrace, "Expected '{'");
        ASTNode[] cases;
        bool[string] seen;
        while (!match(TokenType.RBrace)) {
            string label;
            if (match(TokenType.KwDefault)) label = "default";
            else {
                expect(TokenType.KwCase, "Expected 'case' or 'default'");
                label = "case " ~ parseCaseValue();
            }
            if (label in seen) fail("That case appears twice");
            seen[label] = true;
            expect(TokenType.Colon, "Expected ':'");
            auto outer = variables.dup;
            ASTNode[] body;
            frames ~= Frame(null, false, true);
            while (peek().type != TokenType.KwCase && peek().type != TokenType.KwDefault &&
                   peek().type != TokenType.RBrace && peek().type != TokenType.EOF)
                body ~= parseStatement();
            auto done = frames[$-1];
            frames = frames[0 .. $-1];
            foreach_reverse (d; done.defers) body ~= d;
            variables = outer;
            cases ~= new CaseNode(label, body);
        }
        return new SwitchNode(value, cases);
    }

    private ExprNode parseStdCall(string name) {
        return finishStdCall(name, parseArgs());
    }

    private string formatText(ExprNode[] args, string who) {
        if (args.length == 0) fail(who ~ " needs a format string");
        auto lit = cast(LiteralNode)args[0];
        if (!lit || args[0].type != "string" || !lit.code.startsWith("\""))
            fail(who ~ " needs the format written out in quotes, like \"%d\\n\"");
        return lit.code[1 .. $-1];
    }

    private ExprNode makePrintf(ExprNode[] args) {
        string fmt = formatText(args, "std::printf");
        args = args[1 .. $];
        foreach (a; args) if (a.type == "?") return new CallNode("act_unknown", args, "?");
        string outFmt;
        ExprNode[] outArgs;
        size_t used = 0;
        size_t i = 0;
        while (i < fmt.length) {
            char c = fmt[i];
            if (c == '\\') {
                outFmt ~= c;
                if (i + 1 < fmt.length) outFmt ~= fmt[i + 1];
                i += 2;
                continue;
            }
            if (c != '%') { outFmt ~= c; i++; continue; }
            if (i + 1 < fmt.length && fmt[i + 1] == '%') { outFmt ~= "%%"; i += 2; continue; }
            size_t j = i + 1;
            string spec = "%";
            while (j < fmt.length && "-+ #0".canFind(fmt[j])) spec ~= fmt[j++];
            while (j < fmt.length && isDigit(fmt[j])) spec ~= fmt[j++];
            if (j < fmt.length && fmt[j] == '.') {
                spec ~= fmt[j++];
                while (j < fmt.length && isDigit(fmt[j])) spec ~= fmt[j++];
            }
            while (j < fmt.length && "lhzjt".canFind(fmt[j])) j++;
            if (j >= fmt.length) fail("The format ends in the middle of a % code");
            char conv = fmt[j++];
            if (used >= args.length) fail("The format wants more values than were given");
            auto a = args[used++];
            string t = a.type;
            bool whole = isIntegral(t) || isEnum(t) || t == "bool";
            switch (conv) {
                case 'd', 'i':
                    if (!whole) fail("%" ~ conv ~ " needs a whole number, but got " ~ t);
                    bool wide = t == "long" || t == "ulong";
                    outArgs ~= new CastNode(wide ? "long" : "int", a);
                    outFmt ~= spec ~ (wide ? "ll" : "") ~ conv;
                    break;
                case 'u', 'x', 'X', 'o':
                    if (!whole) fail("%" ~ conv ~ " needs a whole number, but got " ~ t);
                    bool wide = t == "long" || t == "ulong";
                    outArgs ~= new CastNode(wide ? "ulong" : "uint", a);
                    outFmt ~= spec ~ (wide ? "ll" : "") ~ conv;
                    break;
                case 'c':
                    if (t != "char" && t != "byte" && t != "int") fail("%c needs a char, but got " ~ t);
                    outArgs ~= new CastNode("int", a);
                    outFmt ~= spec ~ "c";
                    break;
                case 's':
                    if (t != "string") fail("%s needs a string, but got " ~ t);
                    outArgs ~= a;
                    outFmt ~= spec ~ "s";
                    break;
                case 'f', 'F', 'e', 'E', 'g', 'G':
                    if (!isNumeric(t)) fail("%" ~ conv ~ " needs a number, but got " ~ t);
                    outArgs ~= new CastNode("float", a);
                    outFmt ~= spec ~ conv;
                    break;
                default:
                    fail("Unknown format code %" ~ conv);
            }
            i = j;
        }
        if (used < args.length) fail("More values were given than the format uses");
        return new CallNode("printf", [cast(ExprNode)new LiteralNode("\"" ~ outFmt ~ "\"", "string")] ~ outArgs, "void");
    }

    private ExprNode makeScanf(ExprNode[] args) {
        string fmt = formatText(args, "std::scanf");
        args = args[1 .. $];
        foreach (a; args) if (a.type == "?") return new CallNode("act_unknown", args, "?");
        ScanPiece[] pieces;
        size_t used = 0;
        size_t i = 0;
        ExprNode target(string conv) {
            if (used >= args.length) fail("The format wants more variables than were given");
            ExprNode t = args[used++];
            if (isPointer(t.type)) {
                auto deref = new UnaryOpNode("*", t);
                deref.type = t.type[0 .. $-1];
                t = deref;
            }
            if (!isLvalue(t)) fail("std::scanf reads into variables");
            if (isConstTarget(t)) fail("Can't change a const");
            markAssigned(t);
            return t;
        }
        while (i < fmt.length) {
            char c = fmt[i];
            if (c == ' ' || c == '\t' || c == '\n') {
                if (pieces.length == 0 || pieces[$-1].kind != "ws") { auto p = new ScanPiece(); p.kind = "ws"; pieces ~= p; }
                i++;
                continue;
            }
            if (c == '\\') {
                if (i + 1 >= fmt.length) fail("The format ends in the middle of an escape");
                char e = fmt[i + 1];
                i += 2;
                if (e == 'n' || e == 't' || e == 'r') {
                    if (pieces.length == 0 || pieces[$-1].kind != "ws") { auto p = new ScanPiece(); p.kind = "ws"; pieces ~= p; }
                } else if (e == '\\' || e == '"' || e == '\'') {
                    auto p = new ScanPiece(); p.kind = "lit"; p.text = to!string(cast(int)e); pieces ~= p;
                } else fail("That escape isn't supported in a scanf format");
                continue;
            }
            if (c != '%') {
                auto p = new ScanPiece(); p.kind = "lit"; p.text = to!string(cast(int)c); pieces ~= p;
                i++;
                continue;
            }
            if (i + 1 < fmt.length && fmt[i + 1] == '%') {
                auto p = new ScanPiece(); p.kind = "lit"; p.text = "37"; pieces ~= p;
                i += 2;
                continue;
            }
            size_t j = i + 1;
            int width = 0;
            while (j < fmt.length && isDigit(fmt[j])) width = width * 10 + (fmt[j++] - '0');
            while (j < fmt.length && "lhzjt".canFind(fmt[j])) j++;
            if (j >= fmt.length) fail("The format ends in the middle of a % code");
            char conv = fmt[j++];
            auto p = new ScanPiece();
            p.width = width;
            auto t = target("" ~ conv);
            p.target = t;
            switch (conv) {
                case 'd', 'i':
                    if (!isIntegral(t.type)) fail("%" ~ conv ~ " needs a whole-number variable, but got " ~ t.type);
                    p.kind = "int"; break;
                case 'u', 'x', 'o':
                    if (!isIntegral(t.type)) fail("%" ~ conv ~ " needs a whole-number variable, but got " ~ t.type);
                    p.kind = "uint"; p.base = conv == 'x' ? 16 : conv == 'o' ? 8 : 10; break;
                case 'f', 'e', 'g':
                    if (t.type != "float") fail("%" ~ conv ~ " needs a float variable, but got " ~ t.type);
                    p.kind = "float"; break;
                case 's':
                    if (t.type != "string") fail("%s needs a string variable, but got " ~ t.type);
                    p.kind = "word"; break;
                case 'c':
                    if (t.type != "char" && t.type != "byte") fail("%c needs a char variable, but got " ~ t.type);
                    p.kind = "char"; break;
                default:
                    fail("Unknown format code %" ~ conv);
            }
            pieces ~= p;
            i = j;
        }
        if (used < args.length) fail("More variables were given than the format reads");
        return new ScanfNode(pieces);
    }

    private ExprNode finishStdCall(string name, ExprNode[] args) {
        if (name == "printf") return makePrintf(args);
        if (name == "scanf") return makeScanf(args);
        string[] want;
        string ret, code;
        switch (name) {
            case "toInt": want = ["string"]; ret = "int"; code = "act_to_int"; break;
            case "toLong": want = ["string"]; ret = "long"; code = "act_to_long"; break;
            case "toFloat": want = ["string"]; ret = "float"; code = "act_to_float"; break;
            case "toString":
                if (args.length != 1) fail("Wrong number of arguments for 'std::toString'");
                string t = args[0].type;
                want = [t]; ret = "string";
                if (t == "float") code = "act_float_to_string";
                else if (t == "char") code = "act_char_to_string";
                else if (t == "bool") code = "act_bool_to_string";
                else if (t == "ulong") code = "act_ulong_to_string";
                else if (isIntegral(t) || t == "?") code = "act_long_to_string";
                else fail("std::toString needs a number, char or bool");
                break;
            case "split": want = ["string", "string"]; ret = "string[]"; code = "act_split"; break;
            case "find": want = ["string", "string"]; ret = "int"; code = "act_find"; break;
            case "upper": want = ["string"]; ret = "string"; code = "act_upper"; break;
            case "lower": want = ["string"]; ret = "string"; code = "act_lower"; break;
            case "trim": want = ["string"]; ret = "string"; code = "act_trim"; break;
            case "replace": want = ["string", "string", "string"]; ret = "string"; code = "act_replace"; break;
            case "startsWith": want = ["string", "string"]; ret = "bool"; code = "act_starts_with"; break;
            case "endsWith": want = ["string", "string"]; ret = "bool"; code = "act_ends_with"; break;
            case "contains": want = ["string", "string"]; ret = "bool"; code = "act_contains"; break;
            case "sqrt": want = ["float"]; ret = "float"; code = "sqrt"; break;
            case "readText": want = ["string"]; ret = "string"; code = "act_read_file"; break;
            case "write": want = ["string", "string"]; ret = "bool"; code = "act_write_file"; break;
            case "append": want = ["string", "string"]; ret = "bool"; code = "act_append_file"; break;
            case "exists": want = ["string"]; ret = "bool"; code = "act_exists"; break;
            case "system": want = ["string"]; ret = "int"; code = "system"; break;
            case "getchar": want = []; ret = "int"; code = "getchar"; break;
            default: fail("std has no function '" ~ name ~ "'");
        }
        if (args.length != want.length) fail("Wrong number of arguments for 'std::" ~ name ~ "'");
        foreach (i, ref a; args) a = coerce(a, want[i]);
        return new CallNode(code, args, ret);
    }

    private ExprNode parseCondition() {
        expect(TokenType.LParen, "Expected '('");
        auto cond = parseExpression();
        if (!isTruthy(cond.type)) fail("A condition must be true or false");
        expect(TokenType.RParen, "Expected ')'");
        return cond;
    }

    private ASTNode parseIf() {
        auto cond = parseCondition();
        auto thenB = parseBlock();
        ASTNode[] elseB;
        if (match(TokenType.KwElse)) {
            if (match(TokenType.KwIf)) elseB ~= parseIf();
            else elseB = parseBlock();
        }
        return new IfNode(cond, thenB, elseB);
    }

    private ASTNode parseForeach() {
        expect(TokenType.LParen, "Expected '('");
        string name = expect(TokenType.Identifier, "Expected variable name").value;
        expect(TokenType.Semicolon, "Expected ';'");
        auto first = parseExpression();
        ExprNode stop = null;
        if (match(TokenType.DotDot)) {
            first = coerce(first, "int");
            stop = coerce(parseExpression(), "int");
        } else if (!isArray(first.type) && first.type != "?") {
            fail("foreach needs a range or an array");
        }
        expect(TokenType.RParen, "Expected ')'");
        auto outer = variables.dup;
        declare(name, stop ? "int" : (isArray(first.type) ? elemType(first.type) : "?")).loop = true;
        auto body = parseBlock(true);
        variables = outer;
        if (stop) return new ForeachNode(name, first, stop, body);
        return new ForEachArrayNode(name, first, body, ++tmpCounter);
    }

    private bool isTruthy(string t) { return t == "bool" || isIntegral(t) || t == "?" || isPointer(t); }

    private int precedence(TokenType t) {
        switch (t) {
            case TokenType.OrOr: return 1;
            case TokenType.AndAnd: return 2;
            case TokenType.EqualEqual, TokenType.NotEqual: return 3;
            case TokenType.Less, TokenType.Greater, TokenType.LessEqual, TokenType.GreaterEqual: return 4;
            case TokenType.Pipe: return 5;
            case TokenType.Caret: return 6;
            case TokenType.Amp: return 7;
            case TokenType.KwShl, TokenType.KwShr: return 8;
            case TokenType.Plus, TokenType.Minus, TokenType.Tilde: return 9;
            case TokenType.Star, TokenType.Slash, TokenType.KwMod: return 10;
            default: return 0;
        }
    }

    private ExprNode parseExpression() {
        auto cond = parseBinary(1);
        if (!match(TokenType.Question)) return cond;
        if (!isTruthy(cond.type)) fail("A condition must be true or false");
        auto a = parseExpression();
        expect(TokenType.Colon, "Expected ':' in a ? : choice");
        auto b = parseExpression();
        return new TernaryNode(cond, a, b, commonType(a.type, b.type));
    }

    private string commonType(string a, string b) {
        if (a == b) return a;
        if (a == "?") return b;
        if (b == "?") return a;
        if (isNumeric(a) && isNumeric(b)) return arith(a, b);
        if (a == "null" && isPointer(b)) return b;
        if (b == "null" && isPointer(a)) return a;
        fail("Both sides of ? : need the same type, but got " ~ a ~ " and " ~ b);
        assert(0);
    }

    private ExprNode parseBinary(int minPrec) {
        auto left = parseUnary();
        while (precedence(peek().type) >= minPrec) {
            Token op = consume();
            auto right = parseBinary(precedence(op.type) + 1);
            left = binary(op, left, right);
        }
        return left;
    }

    private string opSymbol(Token op) {
        if (op.type == TokenType.KwMod) return "%";
        if (op.type == TokenType.KwShl) return "<<";
        if (op.type == TokenType.KwShr) return ">>";
        return op.value;
    }

    private ExprNode binary(Token op, ExprNode l, ExprNode r) {
        if (isStruct(l.type) || isStruct(r.type))
            return overloaded(op.type == TokenType.KwMod ? "mod" : op.value, [l, r]);
        string a = l.type, b = r.type;
        bool unknown = a == "?" || b == "?";
        bool numbers = isNumeric(a) && isNumeric(b);
        bool ints = isIntegral(a) && isIntegral(b);
        string sym = opSymbol(op);
        string type;
        switch (op.type) {
            case TokenType.OrOr, TokenType.AndAnd:
                if (!isTruthy(a) || !isTruthy(b)) fail("'" ~ sym ~ "' needs true/false values");
                type = "bool"; break;
            case TokenType.EqualEqual, TokenType.NotEqual:
                if (!unknown && !numbers && !(a == b && (a == "string" || a == "bool" || isPointer(a) || isEnum(a))) &&
                    !(a == "null" && (isPointer(b) || b == "null")) && !(b == "null" && isPointer(a))) fail("Can't compare " ~ a ~ " with " ~ b);
                type = "bool"; break;
            case TokenType.Less, TokenType.Greater, TokenType.LessEqual, TokenType.GreaterEqual:
                if (!unknown && !numbers && !(a == "string" && b == "string") && !(isEnum(a) && a == b)) fail("Can only order numbers, strings or enums");
                type = "bool"; break;
            case TokenType.Tilde:
                if (!unknown && !(a == "string" && b == "string")) fail("'~' joins two strings");
                type = "string"; break;
            case TokenType.KwMod, TokenType.Pipe, TokenType.Caret, TokenType.Amp:
                if (!unknown && !ints) fail("'" ~ (op.type == TokenType.KwMod ? "mod" : sym) ~ "' needs two whole numbers");
                type = arith(a, b); break;
            case TokenType.KwShl, TokenType.KwShr:
                if (!unknown && !ints) fail("'" ~ op.value ~ "' needs two whole numbers");
                type = arith(a, "int"); break;
            default:
                if (!unknown && !numbers) fail("Maths needs numbers (use '~' to join strings)");
                type = arith(a, b);
        }
        return new BinaryOpNode(sym, l, r, type);
    }

    private ExprNode parseUnary() {
        if (match(TokenType.Star)) {
            auto e = parseUnary();
            if (e.type == "?") return e;
            if (!isPointer(e.type)) fail("'*' needs a pointer");
            auto node = new UnaryOpNode("*", e);
            node.type = e.type[0 .. $-1];
            return node;
        }
        if (match(TokenType.Amp)) {
            auto e = parseUnary();
            if (cast(FuncRefNode)e) return e;
            if (!isLvalue(e)) fail("'&' needs a variable, element or field");
            box(e);
            if (e.type == "?") return e;
            auto node = new UnaryOpNode("&", e);
            node.type = e.type ~ "*";
            return node;
        }
        if (peek().type == TokenType.Minus || peek().type == TokenType.Not) {
            string op = consume().value;
            auto e = parseUnary();
            if (op == "-" && isStruct(e.type)) return overloaded("-", [e]);
            bool ok = e.type == "?" || isNumeric(e.type) || (op == "!" && (e.type == "bool" || isPointer(e.type)));
            if (!ok) fail("Can't use '" ~ op ~ "' on " ~ e.type);
            return new UnaryOpNode(op, e);
        }
        return parsePostfix();
    }

    private ExprNode parsePostfix() {
        auto base = parseFactor();
        while (true) {
            if (match(TokenType.LBracket)) {
                dollar ~= base;
                auto index = intLike(parseExpression());
                ExprNode hi = null;
                if (match(TokenType.DotDot)) hi = intLike(parseExpression());
                dollar = dollar[0 .. $-1];
                expect(TokenType.RBracket, "Expected ']'");
                if (base.type == "?") continue;
                if (base.type == "[]" || (!isArray(base.type) && base.type != "string")) fail("Only arrays and strings can use [ ]");
                if (hi) base = new SliceNode(base, index, hi);
                else if (base.type == "string") base = new StrIndexNode(base, index);
                else base = new IndexNode(base, index);
            } else if (match(TokenType.Arrow)) {
                string name = expect(TokenType.Identifier, "Expected a name after '->'").value;
                if (base.type == "?") {
                    if (peek().type == TokenType.LParen) parseArgs();
                    base = new LiteralNode("0", "?");
                    continue;
                }
                if (!isPointer(base.type)) fail("'->' needs a pointer");
                string inner = base.type[0 .. $-1];
                if (hasField(inner, name)) base = field(base, inner, name, true);
                else if (peek().type == TokenType.LParen) base = methodCall(base, name);
                else if (isStruct(inner)) base = field(base, inner, name, true);
                else fail("'->' needs a pointer to a struct or union");
            } else if (match(TokenType.Dot)) {
                string name = expect(TokenType.Identifier, "Expected a name after '.'").value;
                if (base.type == "?") {
                    if (peek().type == TokenType.LParen) parseArgs();
                    base = new LiteralNode("0", "?");
                } else if (hasField(base.type, name)) {
                    base = field(base, base.type, name, false);
                } else if (name == "length" && peek().type != TokenType.LParen && (isArray(base.type) || base.type == "string")) {
                    base = new LengthNode(base);
                } else if (peek().type == TokenType.LParen) {
                    base = methodCall(base, name);
                } else if (isStruct(base.type)) {
                    base = field(base, base.type, name, false);
                } else if (isPointer(base.type)) {
                    fail("Use '->" ~ name ~ "' on a pointer");
                } else {
                    fail("No '." ~ name ~ "' on " ~ base.type);
                }
            } else if (peek().type == TokenType.LParen && isFunc(base.type)) {
                base = callValue(base);
            } else break;
        }
        return base;
    }

    private ExprNode field(ExprNode base, string owner, string name, bool arrow) {
        auto def = ctx.structs[owner];
        auto i = def.fields.countUntil(name);
        if (i < 0) fail(owner ~ " has no field '" ~ name ~ "'");
        return new FieldNode(base, name, def.types[i], arrow);
    }

    private ExprNode[] parseArgs() {
        expect(TokenType.LParen, "Expected '('");
        ExprNode[] args;
        if (peek().type != TokenType.RParen) {
            do { args ~= parseExpression(); } while (match(TokenType.Comma));
        }
        expect(TokenType.RParen, "Expected ')'");
        return args;
    }

    private bool selfMethod(string name) {
        auto keys = fullName(modName, name) in ctx.byName;
        if (!keys) return false;
        foreach (k; *keys) {
            auto types = ctx.paramTypes[k];
            if (types.length && types[0] == methodOf ~ "*") return true;
        }
        return false;
    }

    private ExprNode parseCall(string owner, string name) {
        auto args = parseArgs();
        if (methodOf.length && owner == modName && selfMethod(name))
            args = [cast(ExprNode)new VarNode("this", lookup("this"))] ~ args;
        return finishCall(owner, name, args);
    }

    private int costOf(ExprNode a, string want) {
        string have = a.type;
        if (have == want) return 0;
        if (have == "?" || want == "?") return 1;
        if (have == "null" && isPointer(want)) return 1;
        if (isFunc(have) && isFunc(want)) return sameFunc(have, want) ? 0 : -1;
        if (isNumeric(have) && isNumeric(want)) {
            if (canWiden(have, want)) return 1;
            auto lit = cast(LiteralNode)a;
            if (lit && lit.isInt && isIntegral(want)) return 2;
            return -1;
        }
        if (auto arr = cast(ArrayNode)a)
            if (isArray(want) && (arr.elems.length == 0 || isArray(arr.type == "?" ? want : arr.type))) return 1;
        return -1;
    }

    private string pickOverload(string[] keys, ExprNode[] args) {
        string best;
        int bestCost = int.max;
        bool tie = false;
        foreach (key; keys) {
            auto types = ctx.paramTypes[key];
            size_t d = (key in ctx.defaults) ? ctx.defaults[key].length : 0;
            if (args.length > types.length || args.length + d < types.length) continue;
            int total = 0;
            bool ok = true;
            foreach (i, a; args) {
                int c = costOf(a, types[i]);
                if (c < 0) { ok = false; break; }
                total += c;
            }
            if (!ok) continue;
            if (total < bestCost) { best = key; bestCost = total; tie = false; }
            else if (total == bestCost) tie = true;
        }
        if (best.length && tie && ctx.finalPass) fail("That call matches more than one version of the function");
        return best;
    }

    private ExprNode finishCall(string owner, string name, ExprNode[] args) {
        string fname = fullName(owner, name);
        if (auto gp = fname in ctx.genericFns) {
            auto g = *gp;
            auto targs = explicitTypeArgs;
            explicitTypeArgs = null;
            if (targs.length > g.tparams.length) fail("'" ~ name ~ "' takes " ~ to!string(g.tparams.length) ~ " type argument(s)");
            string[string] bind;
            foreach (i, t; targs) bind[g.tparams[i]] = t;
            bool unknown = false;
            foreach (i, a; args) {
                if (i >= g.patterns.length) break;
                if (a.type == "?" || a.type == "null") { unknown = true; continue; }
                if (!unify(g.patterns[i], a.type, bind, g.tparams))
                    fail("The arguments don't agree on the types for '" ~ name ~ "'");
            }
            string[] bound;
            foreach (t; g.tparams) {
                if (t !in bind) {
                    if (!ctx.finalPass || unknown) return new CallNode("act_unknown", args, "?");
                    fail("Can't tell what " ~ t ~ " should be; write " ~ name ~ "<type>(...)");
                }
                bound ~= bind[t];
            }
            return finishCall(owner, instantiateFunction(g, bound), args);
        }
        if (auto ext = fname in ctx.externs) {
            if (ext.types.length != args.length) fail("Wrong number of arguments for '" ~ name ~ "'");
            foreach (i, ref a; args) a = coerce(a, ext.types[i]);
            return new CallNode(name, args, ext.ret);
        }
        auto keys = fname in ctx.byName;
        if (!keys) {
            if (ctx.finalPass) fail("No function called '" ~ fname ~ "'");
            return new CallNode("act_unknown", args, "?");
        }
        string key = pickOverload(*keys, args);
        if (!key.length) {
            if (!ctx.finalPass) return new CallNode("act_unknown", args, "?");
            string given;
            foreach (i, a; args) given ~= (i > 0 ? ", " : "") ~ a.type;
            fail("No version of '" ~ name ~ "' takes (" ~ given ~ "). It exists as: " ~ (*keys).join(", "));
        }
        auto types = ctx.paramTypes[key];
        foreach (i, ref a; args) a = coerce(a, types[i]);
        if (auto defs = key in ctx.defaults) {
            size_t first = types.length - (*defs).length;
            for (size_t i = args.length; i < types.length; i++) args ~= (*defs)[i - first];
        }
        string ret = ctx.returnTypes.get(key, "?");
        return new CallNode(ctx.cnames[key], args, ret == "null" ? "?" : ret);
    }

    private ExprNode functionRef(string owner, string name) {
        auto keys = fullName(owner, name) in ctx.byName;
        if (!keys) return ctx.finalPass ? null : new LiteralNode("0", "?");
        if ((*keys).length != 1) fail("'" ~ name ~ "' has several versions, so it can't be used as a value");
        string key = (*keys)[0];
        string ret = ctx.returnTypes.get(key, "?");
        return new FuncRefNode(ctx.cnames[key], (ret == "null" ? "?" : ret) ~ " function(" ~ ctx.paramTypes[key].join(",") ~ ")");
    }

    private bool isStdFn(string name) {
        return ["toInt", "toLong", "toFloat", "toString", "split", "find", "upper", "lower", "trim", "replace",
                "startsWith", "endsWith", "contains", "sqrt", "readText", "write", "append", "exists", "system"].canFind(name);
    }

    private bool hasField(string type, string name) {
        return isStruct(type) && ctx.structs[type].fields.canFind(name);
    }

    private ExprNode methodCall(ExprNode base, string name) {
        string structName;
        if (isStruct(base.type)) structName = base.type;
        else if (isPointer(base.type) && isStruct(base.type[0 .. $-1])) structName = base.type[0 .. $-1];
        if (structName.length) {
            if (structName in ctx.instOf) mergeInst(structName);
            string owner = ctx.structOwner.get(structName, modName);
            auto keys = fullName(owner, name) in ctx.byName;
            bool isMethod = false;
            if (keys) foreach (k; *keys) {
                auto types = ctx.paramTypes[k];
                if (types.length && types[0] == structName ~ "*") isMethod = true;
            }
            if (isMethod) {
                auto rest = parseArgs();
                if (!isStruct(base.type)) return finishCall(owner, name, [base] ~ rest);
                if (isLvalue(base)) {
                    markAssigned(base);
                    return finishCall(owner, name, [cast(ExprNode)new AddrNode(base)] ~ rest);
                }
                auto self = new LiteralNode("&act_self", structName ~ "*");
                return new TempReceiverNode(base, finishCall(owner, name, [cast(ExprNode)self] ~ rest));
            }
        }
        auto args = [base] ~ parseArgs();
        string own = fullName(modName, name);
        if ((own in ctx.byName) || (own in ctx.externs)) return finishCall(modName, name, args);
        if (hasStd && isStdFn(name)) return finishStdCall(name, args);
        if (!ctx.finalPass) return new CallNode("act_unknown", args, "?");
        fail("No function called '" ~ name ~ "' to use on a " ~ base.type);
        assert(0);
    }

    private ExprNode callValue(ExprNode fn) {
        auto args = parseArgs();
        auto ps = funcParams(fn.type);
        if (args.length != ps.length) fail("That function value takes " ~ to!string(ps.length) ~ " argument(s)");
        foreach (i, ref a; args) a = coerce(a, ps[i]);
        return new CallValueNode(fn, args, funcRet(fn.type));
    }

    private ExprNode parseStructLit(string name) {
        auto def = ctx.structs[name];
        if (def.isUnion) fail("Set a union's fields one at a time");
        auto args = parseArgs();
        if (args.length != def.fields.length) fail(name ~ " needs a value for each field");
        foreach (i, ref a; args) a = coerce(a, def.types[i]);
        return new StructLitNode(name, args);
    }

    private bool isCastKeyword(TokenType t) {
        return t == TokenType.KwInt || t == TokenType.KwFloat || t == TokenType.KwBool || t == TokenType.KwChar ||
               t == TokenType.KwByte || t == TokenType.KwLong || t == TokenType.KwUint || t == TokenType.KwUlong;
    }

    private ExprNode castTo(string target, ExprNode e) {
        if (e.type == "?") return new CastNode(target, e);
        if (target == "bool") {
            if (!isTruthy(e.type)) fail("bool(...) needs a number or pointer");
        } else if (!isNumeric(e.type) && !isEnum(e.type)) {
            fail("Can't turn a " ~ e.type ~ " into a " ~ target);
        }
        return new CastNode(target, e);
    }

    private ExprNode parseFactor() {
        if (peek().type == TokenType.Number) {
            string val = consume().value;
            if (val.canFind('.')) return new LiteralNode(val, "float");
            ulong v;
            try {
                if (val.startsWith("0x") || val.startsWith("0X")) v = to!ulong(val[2 .. $], 16);
                else if (val.startsWith("0b") || val.startsWith("0B")) v = to!ulong(val[2 .. $], 2);
                else v = to!ulong(val);
            } catch (Exception e) {
                fail("That number is too big or not valid");
            }
            LiteralNode lit;
            if (v <= int.max) lit = new LiteralNode(val, "int");
            else if (v <= long.max) lit = new LiteralNode(to!string(v) ~ "LL", "long");
            else lit = new LiteralNode(to!string(v) ~ "ULL", "ulong");
            lit.isInt = true;
            lit.uval = v;
            return lit;
        }
        if (peek().type == TokenType.CharLiteral) return new LiteralNode("'" ~ consume().value ~ "'", "char");
        if (isCastKeyword(peek().type) && tokens[idx+1].type == TokenType.LParen) {
            string target = consume().value;
            consume();
            auto e = parseExpression();
            expect(TokenType.RParen, "Expected ')'");
            return castTo(target, e);
        }
        if (peek().type == TokenType.StringLiteral) return new LiteralNode("\"" ~ consume().value ~ "\"", "string");
        if (match(TokenType.KwTrue)) return new LiteralNode("true", "bool");
        if (match(TokenType.KwFalse)) return new LiteralNode("false", "bool");
        if (match(TokenType.LParen)) {
            auto e = parseExpression();
            expect(TokenType.RParen, "Expected ')'");
            return e;
        }
        if (match(TokenType.KwNull)) return new LiteralNode("0", "null");
        if (match(TokenType.Dollar)) {
            if (dollar.length == 0) fail("'$' only works inside [ ]");
            auto base = dollar[$-1];
            if (!cast(VarNode)base && !cast(FieldNode)base) fail("Use '$' on a variable or field");
            return new LengthNode(base);
        }
        if (match(TokenType.LBracket)) {
            ExprNode[] elems;
            string type = "";
            bool sawEmpty = false;
            while (peek().type != TokenType.RBracket) {
                auto e = parseExpression();
                if (e.type == "void" || e.type == "null" || isFunc(e.type)) fail("Arrays can't hold that");
                if (e.type == "[]") {
                    sawEmpty = true;
                } else if (type == "") type = e.type;
                else if (e.type != type) {
                    if (isNumeric(type) && isNumeric(e.type)) type = arith(type, e.type);
                    else if (type != "?" && e.type != "?") fail("Mixed types in array");
                }
                elems ~= e;
                if (!match(TokenType.Comma)) break;
            }
            expect(TokenType.RBracket, "Expected ']'");
            if (type == "" && sawEmpty) type = "[]";
            if (isArray(type))
                foreach (el; elems) if (auto inner = cast(ArrayNode)el) if (inner.type == "[]") inner.type = type;
            return new ArrayNode(elems, type == "?" ? "?" : type ~ "[]");
        }
        if (peek().type == TokenType.Identifier) {
            if (peek().value == "std") {
                consume();
                expect(TokenType.Scope, "Expected '::'");
                string[string] constants = [
                    "endl": `"\n"`, "space": `" "`, "tab": `"\t"`,
                    "comma": `", "`, "quote": `"\""`
                ];
                string member = expect(TokenType.Identifier, "Expected a name after 'std::'").value;
                if (auto code = member in constants) return new LiteralNode(*code, "string");
                if (member == "EOF") return new LiteralNode("(-1)", "int");
                if (!hasStd) fail("Add 'import std;' before using std::" ~ member);
                return parseStdCall(member);
            }
            string name = consume().value;
            if (match(TokenType.Scope)) {
                if (!mod.imports.canFind(name)) fail("Add 'import " ~ name ~ ";' first");
                string member = expect(TokenType.Identifier, "Expected a name after '::'").value;
                if (member in ctx.enums && ctx.enumOwner.get(member, "") == name && match(TokenType.Dot)) {
                    string enumMember = expect(TokenType.Identifier, "Expected an enum member").value;
                    if (!ctx.enums[member].members.canFind(enumMember)) fail(member ~ " has no member '" ~ enumMember ~ "'");
                    return new LiteralNode("e_" ~ member ~ "_" ~ enumMember, member);
                }
                if (member in ctx.structs && ctx.structOwner.get(member, "") == name && peek().type == TokenType.LParen)
                    return parseStructLit(member);
                if (peek().type == TokenType.Less && member in ctx.genericStructs &&
                    ctx.genericStructs[member].mod == name) {
                    auto targs = parseTypeArgs();
                    string inst = instantiateStruct(member, targs);
                    if (peek().type != TokenType.LParen)
                        fail("Write " ~ member ~ "<...>(values) to make one");
                    return parseStructLit(inst);
                }
                if (peek().type == TokenType.Less && fullName(name, member) in ctx.genericFns) {
                    explicitTypeArgs = parseTypeArgs();
                    return parseCall(name, member);
                }
                if (peek().type == TokenType.LParen) return parseCall(name, member);
                auto g = fullName(name, member) in ctx.globals;
                if (g) return new VarNode(member, *g);
                auto fr = functionRef(name, member);
                if (fr) return fr;
                fail("'" ~ name ~ "' has no '" ~ member ~ "'");
            }
            if (name in ctx.enums && ctx.enumOwner.get(name, "") == modName) {
                if (match(TokenType.Dot)) {
                    string member = expect(TokenType.Identifier, "Expected an enum member").value;
                    if (!ctx.enums[name].members.canFind(member)) fail(name ~ " has no member '" ~ member ~ "'");
                    return new LiteralNode("e_" ~ name ~ "_" ~ member, name);
                }
                if (match(TokenType.LParen)) {
                    auto e = parseExpression();
                    expect(TokenType.RParen, "Expected ')'");
                    return castTo(name, e);
                }
                fail("Use an enum like " ~ name ~ ".Member");
            }
            if (peek().type == TokenType.Less && fullName(modName, name) in ctx.genericFns && !lookup(name)) {
                explicitTypeArgs = parseTypeArgs();
                return parseCall(modName, name);
            }
            if (name in ctx.genericStructs && ctx.genericStructs[name].mod != modName)
                fail("Imported type '" ~ name ~ "' must be qualified as " ~ ctx.genericStructs[name].mod ~ "::" ~ name);
            if (name in ctx.genericStructs && peek().type != TokenType.Less)
                fail("'" ~ name ~ "' needs type arguments, like " ~ name ~ "<int>");
            if (name in ctx.genericStructs && peek().type == TokenType.Less) {
                auto targs = parseTypeArgs();
                string inst = instantiateStruct(name, targs);
                if (peek().type != TokenType.LParen) fail("Write " ~ name ~ "<...>(values) to make one");
                return parseStructLit(inst);
            }
            if (peek().type == TokenType.LParen) {
                auto v = lookup(name);
                if (!(v && isFunc(v.type))) {
                    if (name in ctx.structs && ctx.structOwner.get(name, "") != modName)
                        fail("Imported type '" ~ name ~ "' must be qualified as " ~ ctx.structOwner[name] ~ "::" ~ name);
                    return name in ctx.structs ? parseStructLit(name) : parseCall(modName, name);
                }
            }
            auto info = lookup(name);
            if (!info && methodOf.length && hasField(methodOf, name))
                return field(new VarNode("this", lookup("this")), methodOf, name, true);
            if (!info) {
                auto fr = functionRef(modName, name);
                if (fr) return fr;
                fail("'" ~ name ~ "' has not been declared");
            }
            return new VarNode(name, info);
        }
        fail("Unexpected token in expression");
        assert(0);
    }
}

