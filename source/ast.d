module ast;

import std.string : replace, endsWith;
import std.conv : to;

import std.algorithm : canFind, max;
import std.string : indexOf;
import std.ascii : isAlphaNum;
import std.array : join;

bool isArray(string t) { return t.endsWith("[]"); }
string elemType(string t) { return t[0 .. $-2]; }
bool isPointer(string t) { return t.endsWith("*"); }
bool isFunc(string t) { return t.canFind(" function(") && t.endsWith(")"); }

bool[string] enumNames;
string[string] typeDisplay;
string[][string] enumMembers;
string[string] arrayElems;
StructDef[string] structDefs;
int printCounter;
string[] fnTypedefs;
bool[string] fnTypedefSeen;

void resetRegistries() {
    enumNames = null;
    typeDisplay = null;
    enumMembers = null;
    arrayElems = null;
    structDefs = null;
    printCounter = 0;
    fnTypedefs = null;
    fnTypedefSeen = null;
}

string sanitize(string t) {
    string r;
    foreach (c; t) r ~= isAlphaNum(c) ? c : '_';
    return r;
}

string funcRet(string t) { return t[0 .. t.indexOf(" function(")]; }

string[] funcParams(string t) {
    size_t start = t.indexOf(" function(") + 10;
    string inside = t[start .. $-1];
    string[] parts;
    int depth = 0;
    size_t from = 0;
    foreach (i, c; inside) {
        if (c == '(') depth++;
        else if (c == ')') depth--;
        else if (c == ',' && depth == 0) { parts ~= inside[from .. i]; from = i + 1; }
    }
    if (inside.length) parts ~= inside[from .. $];
    return parts;
}

bool sameFunc(string a, string b) {
    auto i = a.indexOf(" function("), j = b.indexOf(" function(");
    if (i < 0 || j < 0) return false;
    string ra = a[0 .. i], rb = b[0 .. j];
    return a[i .. $] == b[j .. $] && (ra == rb || ra == "?" || rb == "?");
}

bool isIntegral(string t) {
    return t == "int" || t == "char" || t == "byte" || t == "uint" || t == "long" || t == "ulong";
}
bool isNumeric(string t) { return isIntegral(t) || t == "float"; }
bool isBasic(string t) {
    return isNumeric(t) || t == "bool" || t == "string" || t == "void" || t == "?" || t == "null";
}
bool isEnum(string t) { return (t in enumNames) !is null; }
bool isStruct(string t) {
    return !isArray(t) && !isPointer(t) && !isFunc(t) && !isBasic(t) && !isEnum(t);
}

int rankOf(string t) {
    switch (t) {
        case "char", "byte": return 1;
        case "int": return 2;
        case "uint": return 3;
        case "long": return 4;
        case "ulong": return 5;
        default: return 0;
    }
}

string arith(string a, string b) {
    if (a == "?" && isNumeric(b)) return arith(b, "int");
    if (b == "?" && isNumeric(a)) return arith(a, "int");
    if (a == "?" || b == "?") return "?";
    if (a == "float" || b == "float") return "float";
    int r = max(rankOf(a), rankOf(b), 2);
    return r == 2 ? "int" : r == 3 ? "uint" : r == 4 ? "long" : "ulong";
}

bool canWiden(string from, string to) {
    if (from == to) return true;
    if (to == "float") return isNumeric(from);
    switch (to) {
        case "int", "uint": return from == "char" || from == "byte";
        case "long": return from == "char" || from == "byte" || from == "int" || from == "uint";
        case "ulong": return from == "char" || from == "byte" || from == "uint";
        default: return false;
    }
}

string arrName(string elem) {
    string n;
    if (isArray(elem)) n = arrName(elemType(elem)) ~ "_arr";
    else if (isPointer(elem)) n = arrName(elem[0 .. $-1]) ~ "_ptr";
    else if (isStruct(elem)) n = "s_" ~ elem;
    else if (isEnum(elem)) n = "e_" ~ elem;
    else n = elem;
    arrayElems[n] = cType(elem);
    return n;
}

string fnTypeName(string t) {
    string name = "act_fn_" ~ sanitize(t);
    if (name !in fnTypedefSeen) {
        fnTypedefSeen[name] = true;
        string[] ps;
        foreach (p; funcParams(t)) ps ~= cType(p);
        fnTypedefs ~= "typedef " ~ cType(funcRet(t)) ~ " (*" ~ name ~ ")(" ~ (ps.length ? ps.join(", ") : "void") ~ ");";
    }
    return name;
}

string cType(string t) {
    if (isFunc(t)) return fnTypeName(t);
    if (isPointer(t)) return cType(t[0 .. $-1]) ~ "*";
    if (isArray(t)) return "act_" ~ arrName(elemType(t)) ~ "_arr*";
    if (isStruct(t)) return "s_" ~ t;
    if (isEnum(t)) return "e_" ~ t;
    switch (t) {
        case "float": return "double";
        case "string": return "const char*";
        case "byte": return "unsigned char";
        case "long": return "long long";
        case "uint": return "unsigned int";
        case "ulong": return "unsigned long long";
        default: return t;
    }
}

string printCode(string expr, string type, bool nested = false) {
    if (isEnum(type)) {
        string cases;
        foreach (m; enumMembers[type])
            cases ~= "case e_" ~ type ~ "_" ~ m ~ ": act_n = \"" ~ m ~ "\"; break; ";
        return "{ const char* act_n = \"?\"; switch (" ~ expr ~ ") { " ~ cases ~ "default: break; } fputs(act_n, stdout); }";
    }
    if (isArray(type)) {
        string id = to!string(++printCounter);
        string a = "pa" ~ id, i = "pi" ~ id;
        string item = printCode(a ~ "->data[" ~ i ~ "]", elemType(type), true);
        return "{ " ~ cType(type) ~ " " ~ a ~ " = " ~ expr ~ "; fputc('[', stdout); for (int " ~ i ~ " = 0; " ~ i ~ " < " ~ a ~
            "->length; " ~ i ~ "++) { if (" ~ i ~ ") fputs(\", \", stdout); " ~ item ~ " } fputc(']', stdout); }";
    }
    if (isStruct(type)) {
        auto def = structDefs[type];
        string v = "ps" ~ to!string(++printCounter);
        string body;
        foreach (k, f; def.fields)
            body ~= (k ? "fputs(\", \", stdout); " : "") ~ printCode(v ~ ".u_" ~ f, def.types[k], true) ~ " ";
        return "{ " ~ cType(type) ~ " " ~ v ~ " = " ~ expr ~ "; fputs(\"" ~ typeDisplay.get(type, type) ~ "(\", stdout); " ~ body ~ "fputc(')', stdout); }";
    }
    if (isPointer(type))
        return "{ const void* act_p = (const void*)(" ~ expr ~ "); if (act_p) printf(\"%p\", act_p); else fputs(\"null\", stdout); }";
    if (nested && type == "string")
        return "{ fputc('\"', stdout); fputs(" ~ expr ~ ", stdout); fputc('\"', stdout); }";
    if (nested && type == "char")
        return "{ fputc('\\'', stdout); fputc((int)(" ~ expr ~ "), stdout); fputc('\\'', stdout); }";
    switch (type) {
        case "int": return "printf(\"%d\", " ~ expr ~ ");";
        case "byte", "uint": return "printf(\"%u\", (unsigned)(" ~ expr ~ "));";
        case "long": return "printf(\"%lld\", " ~ expr ~ ");";
        case "ulong": return "printf(\"%llu\", " ~ expr ~ ");";
        case "float": return "printf(\"%g\", " ~ expr ~ ");";
        case "char": return "fputc((int)(" ~ expr ~ "), stdout);";
        case "bool": return "fputs(" ~ expr ~ " ? \"true\" : \"false\", stdout);";
        default: return "fputs(" ~ expr ~ ", stdout);";
    }
}
//this is gerry, say hello to gerry!

class Gerry{
    string name;
    int age;
    string favoriteColor;
    this(string name, int age, string favoriteColor){
        this.name = name;
        this.age = age;
        this.favoriteColor = favoriteColor;
    }
}
// he does absolutely nothing. 


abstract class ASTNode {
    abstract string toC();
}

string blockToC(ASTNode[] body) {
    string res = "{\n";
    foreach (s; body) res ~= "    " ~ s.toC().replace("\n", "\n    ") ~ "\n";
    return res ~ "}";
}

string boxToC(string name, string type, string value) {
    string t = cType(type);
    return t ~ "* u_" ~ name ~ " = act_check(ACT_ALLOC(sizeof(" ~ t ~ ")));\n*u_" ~ name ~ " = " ~ value ~ ";";
}

abstract class ExprNode : ASTNode {
    string type = "int";
}

class LiteralNode : ExprNode {
    string code;
    bool isInt;
    ulong uval;
    this(string code, string type) { this.code = code; this.type = type; }
    override string toC() { return code; }
}

class VarInfo {
    string type;
    bool boxed, loop, isConst, isGlobal, fixed, volatileVar;
    int tryLevel;
    string cname, literal;
    this(string type) { this.type = type; }
}

class VarNode : ExprNode {
    string name;
    VarInfo info;
    this(string name, VarInfo info) { this.name = name; this.info = info; this.type = info.type; }
    override string toC() {
        string c = info.isGlobal ? info.cname : "u_" ~ name;
        return info.boxed ? "(*" ~ c ~ ")" : c;
    }
}

class BinaryOpNode : ExprNode {
    string op;
    ExprNode left, right;
    this(string op, ExprNode left, ExprNode right, string type) {
        this.op = op; this.left = left; this.right = right; this.type = type;
    }
    override string toC() {
        string l = left.toC(), r = right.toC();
        if (op == "~") return "act_concat(" ~ l ~ ", " ~ r ~ ")";
        if (left.type == "string" && (op == "==" || op == "!=" || op == "<" || op == ">" || op == "<=" || op == ">="))
            return "(strcmp(" ~ l ~ ", " ~ r ~ ") " ~ op ~ " 0)";
        if (isIntegral(left.type) && isIntegral(right.type) && (op == "/" || op == "%"))
            return (op == "/" ? "act_div(" : "act_mod(") ~ l ~ ", " ~ r ~ ")";
        if (isIntegral(left.type) && isIntegral(right.type) && (op == "<<" || op == ">>"))
            return (op == "<<" ? "act_shl(" : "act_shr(") ~ l ~ ", " ~ r ~ ")";
        return "(" ~ l ~ " " ~ op ~ " " ~ r ~ ")";
    }
}

class UnaryOpNode : ExprNode {
    string op;
    ExprNode expr;
    this(string op, ExprNode expr) { this.op = op; this.expr = expr; this.type = op == "!" ? "bool" : ((expr.type == "char" || expr.type == "byte") ? "int" : expr.type); }
    override string toC() { return op == "*" ? "(*ACT_NN(" ~ expr.toC() ~ "))" : "(" ~ op ~ expr.toC() ~ ")"; }
}

class ArrayNode : ExprNode {
    ExprNode[] elems;
    this(ExprNode[] elems, string type) { this.elems = elems; this.type = type; }
    override string toC() {
        string name = "act_" ~ arrName(elemType(type)) ~ "_arr_of(";
        if (elems.length == 0) return name ~ "0, 0)";
        string items;
        foreach (i, e; elems) items ~= (i > 0 ? ", " : "") ~ e.toC();
        return name ~ to!string(elems.length) ~ ", (" ~ cType(elemType(type)) ~ "[]){" ~ items ~ "})";
    }
}

class IndexNode : ExprNode {
    ExprNode arr, index;
    this(ExprNode arr, ExprNode index) { this.arr = arr; this.index = index; this.type = elemType(arr.type); }
    override string toC() {
        return "(*act_" ~ arrName(type) ~ "_arr_at(" ~ arr.toC() ~ ", " ~ index.toC() ~ "))";
    }
}

class LengthNode : ExprNode {
    ExprNode obj;
    this(ExprNode obj) { this.obj = obj; }
    override string toC() {
        if (obj.type == "string") return "((int)strlen(" ~ obj.toC() ~ "))";
        return "(" ~ obj.toC() ~ "->length)";
    }
}

class CallNode : ExprNode {
    string name;
    ExprNode[] args;
    this(string name, ExprNode[] args, string type) { this.name = name; this.args = args; this.type = type; }
    override string toC() {
        string res = name ~ "(";
        foreach (i, a; args) res ~= (i > 0 ? ", " : "") ~ a.toC();
        return res ~ ")";
    }
}

class PrintNode : ASTNode {
    ExprNode[] parts;
    this(ExprNode[] parts) { this.parts = parts; }
    override string toC() {
        static ExprNode[] split(ExprNode e) {
            auto b = cast(BinaryOpNode) e;
            if (b && b.op == "~" && b.left.type == "string" && b.right.type == "string"
                && (cast(LiteralNode) b.right || cast(VarNode) b.right))
                return split(b.left) ~ b.right;
            return [e];
        }
        static bool plain(string c) {
            foreach (ch; c)
                if (!(ch == '_' || ch == '.' || (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')))
                    return false;
            return true;
        }
        string[] res;
        string fmt, args, single;
        int count;
        void flush() {
            if (count == 1) res ~= single;
            else if (count) res ~= "printf(\"" ~ fmt ~ "\"" ~ args ~ ");";
            fmt = args = ""; count = 0;
        }
        foreach (part; parts) foreach (p; split(part)) {
            string c = p.toC(), spec, text;
            if (cast(LiteralNode) p && p.type == "string" && c.length >= 2 && c[0] == '"') {
                foreach (ch; c[1 .. $ - 1]) text ~= ch == '%' ? "%%" : [ch].idup;
                foreach (i; 0 .. c.length - 1) if (c[i] == '\\' && c[i + 1] == 'x') { text ~= "\" \""; break; }
            } else if (plain(c)) {
                if (p.type == "int") spec = "%d";
                else if (p.type == "long") spec = "%lld";
                else if (p.type == "float") spec = "%g";
                else if (p.type == "string") spec = "%s";
            }
            if (text.length || spec.length) {
                fmt ~= text ~ spec;
                if (spec.length) args ~= ", " ~ c;
                single = printCode(c, p.type);
                count++;
            } else {
                flush();
                res ~= printCode(c, p.type);
            }
        }
        flush();
        string joined;
        foreach (i, r; res) joined ~= (i ? "\n" : "") ~ r;
        return joined;
    }
}

class InputNode : ASTNode {
    ExprNode target;
    this(ExprNode target) { this.target = target; }
    override string toC() {
        return target.toC() ~ " = act_read_" ~ target.type ~ "();";
    }
}

class DeclNode : ASTNode {
    string name;
    ExprNode expr;
    VarInfo info;
    this(string name, ExprNode expr, VarInfo info) { this.name = name; this.expr = expr; this.info = info; }
    override string toC() {
        if (info.boxed) return boxToC(name, expr.type, expr.toC());
        return cType(expr.type) ~ (info.volatileVar ? " volatile u_" : " u_") ~ name ~ " = " ~ expr.toC() ~ ";";
    }
}

class AssignNode : ASTNode {
    ExprNode target, expr;
    string op;
    this(ExprNode target, string op, ExprNode expr) { this.target = target; this.op = op; this.expr = expr; }
    override string toC() {
        if (op == "~=") {
            if (isArray(target.type))
                return "act_" ~ arrName(elemType(target.type)) ~ "_arr_push(" ~ target.toC() ~ ", " ~ expr.toC() ~ ");";
            return target.toC() ~ " = act_concat(" ~ target.toC() ~ ", " ~ expr.toC() ~ ");";
        }
        if (op == "/=" && isIntegral(target.type) && isIntegral(expr.type))
            return target.toC() ~ " = act_div(" ~ target.toC() ~ ", " ~ expr.toC() ~ ");";
        return target.toC() ~ " " ~ op ~ " " ~ expr.toC() ~ ";";
    }
}

class RawNode : ASTNode {
    ASTNode inner;
    string code;
    this(ASTNode inner) { this.inner = inner; }
    this(string code) { this.code = code; }
    override string toC() { return (inner ? inner.toC() : code) ~ ";"; }
}

class IfNode : ASTNode {
    ExprNode cond;
    ASTNode[] thenB, elseB;
    this(ExprNode cond, ASTNode[] thenB, ASTNode[] elseB) { this.cond = cond; this.thenB = thenB; this.elseB = elseB; }
    override string toC() {
        string res = "if (" ~ cond.toC() ~ ") " ~ blockToC(thenB);
        if (elseB.length > 0) res ~= " else " ~ blockToC(elseB);
        return res;
    }
}

class WhileNode : ASTNode {
    ExprNode cond;
    ASTNode[] body;
    this(ExprNode cond, ASTNode[] body) { this.cond = cond; this.body = body; }
    override string toC() { return "while (" ~ cond.toC() ~ ") " ~ blockToC(body); }
}

class ForeachNode : ASTNode {
    string varName;
    ExprNode start, stop;
    ASTNode[] body;
    this(string varName, ExprNode start, ExprNode stop, ASTNode[] body) {
        this.varName = varName; this.start = start; this.stop = stop; this.body = body;
    }
    override string toC() {
        string v = "u_" ~ varName;
        return "for (int " ~ v ~ " = " ~ start.toC() ~ "; " ~ v ~ " < " ~ stop.toC() ~ "; " ~ v ~ "++) " ~ blockToC(body);
    }
}

class ForEachArrayNode : ASTNode {
    string varName;
    ExprNode arr;
    ASTNode[] body;
    int id;
    this(string varName, ExprNode arr, ASTNode[] body, int id) {
        this.varName = varName; this.arr = arr; this.body = body; this.id = id;
    }
    override string toC() {
        string a = "arr_" ~ to!string(id), i = "i_" ~ to!string(id);
        ASTNode item = new RawNode(cType(elemType(arr.type)) ~ " u_" ~ varName ~ " = " ~ a ~ "->data[" ~ i ~ "]");
        return "{\n    " ~ cType(arr.type) ~ " " ~ a ~ " = " ~ arr.toC() ~ ";\n    " ~
            ("for (int " ~ i ~ " = 0; " ~ i ~ " < " ~ a ~ "->length; " ~ i ~ "++) " ~
             blockToC(item ~ body)).replace("\n", "\n    ") ~ "\n}";
    }
}

class FunctionDefNode : ASTNode {
    string name, returnType;
    string[] params, paramTypes;
    ASTNode[] body;
    VarInfo[] infos;
    string[] startup;
    bool isStatic;
    this(string name, string returnType, string[] params, string[] paramTypes, ASTNode[] body) {
        this.name = name; this.returnType = returnType;
        this.params = params; this.paramTypes = paramTypes; this.body = body;
    }

    string signature() {
        if (name == "main") return params.length ? "int main(int argc, char** argv)" : "int main(void)";
        string res = (isStatic ? "static " : "") ~ cType(returnType) ~ " " ~ name ~ "(";
        foreach (i, p; params) res ~= (i > 0 ? ", " : "") ~ cType(paramTypes[i]) ~ (i < infos.length && infos[i].boxed ? " p_" : (i < infos.length && infos[i].volatileVar ? " volatile u_" : " u_")) ~ p;
        return res ~ (params.length == 0 ? "void)" : ")");
    }

    override string toC() {
        string end = "return 0;";
        if (returnType == "void") end = "return;";
        else if (returnType == "string") end = "return \"\";";
        else if (isArray(returnType)) end = "return act_" ~ arrName(elemType(returnType)) ~ "_arr_of(0, 0);";
        else if (isStruct(returnType)) end = "return (" ~ cType(returnType) ~ "){0};";
        ASTNode[] full = body;
        if (body.length == 0 || !cast(ReturnNode)body[$-1]) full ~= new LiteralNode(end, "void");
        if (name == "main") {
            ASTNode[] first = [new LiteralNode("ACT_INIT();", "void")];
            foreach (line; startup) first ~= new LiteralNode(line, "void");
            if (params.length) {
                string value = "act_string_arr_of(argc, (const char**)argv)";
                string code = infos[0].boxed ? boxToC(params[0], "string[]", value)
                                             : "act_string_arr* u_" ~ params[0] ~ " = " ~ value ~ ";";
                first ~= new LiteralNode(code, "void");
            }
            full = first ~ full;
        } else {
            foreach_reverse (i, info; infos) {
                if (info.boxed) full = new LiteralNode(boxToC(params[i], info.type, "p_" ~ params[i]), "void") ~ full;
            }
        }
        return signature() ~ " " ~ blockToC(full);
    }
}

class ReturnNode : ASTNode {
    ExprNode expr;
    ASTNode[] defers;
    this(ExprNode expr, ASTNode[] defers = null) { this.expr = expr; this.defers = defers; }
    override string toC() {
        if (defers.length == 0) return expr ? "return " ~ expr.toC() ~ ";" : "return;";
        string run;
        foreach (d; defers) run ~= d.toC() ~ " ";
        if (!expr) return "{ " ~ run ~ "return; }";
        return "{ " ~ cType(expr.type) ~ " act_ret = " ~ expr.toC() ~ "; " ~ run ~ "return act_ret; }";
    }
}

class SliceNode : ExprNode {
    ExprNode obj, lo, hi;
    this(ExprNode obj, ExprNode lo, ExprNode hi) { this.obj = obj; this.lo = lo; this.hi = hi; this.type = obj.type; }
    override string toC() {
        string fn = type == "string" ? "act_str_slice" : "act_" ~ arrName(elemType(type)) ~ "_arr_slice";
        return fn ~ "(" ~ obj.toC() ~ ", " ~ lo.toC() ~ ", " ~ hi.toC() ~ ")";
    }
}

class FieldNode : ExprNode {
    ExprNode obj;
    string field;
    bool arrow;
    this(ExprNode obj, string field, string type, bool arrow) {
        this.obj = obj; this.field = field; this.type = type; this.arrow = arrow;
    }
    override string toC() { return arrow ? "ACT_NN(" ~ obj.toC() ~ ")->u_" ~ field : obj.toC() ~ ".u_" ~ field; }
}

class StructLitNode : ExprNode {
    ExprNode[] args;
    this(string type, ExprNode[] args) { this.type = type; this.args = args; }
    override string toC() {
        string items;
        foreach (i, a; args) items ~= (i > 0 ? ", " : "") ~ a.toC();
        return "((" ~ cType(type) ~ "){" ~ items ~ "})";
    }
}

class StructDef {
    string name;
    string[] fields, types;
    bool isUnion, isInstance;
    this(string name, bool isUnion) { this.name = name; this.isUnion = isUnion; }
    string keyword() { return isUnion ? "union" : "struct"; }
    string toC() {
        string res = keyword() ~ " s_" ~ name ~ " {\n";
        foreach (i, f; fields) res ~= "    " ~ cType(types[i]) ~ " u_" ~ f ~ ";\n";
        res ~= "};";
        if (isInstance) return "#ifndef ACT_DEF_" ~ name ~ "\n#define ACT_DEF_" ~ name ~ "\n" ~ res ~ "\n#endif";
        return res;
    }
}

class EnumDef {
    string name;
    string[] members;
    long[] values;
    string toC() {
        string items;
        foreach (i, m; members) items ~= (i ? ", " : "") ~ "e_" ~ name ~ "_" ~ m ~ " = " ~ to!string(values[i]);
        return "typedef enum { " ~ items ~ " } e_" ~ name ~ ";";
    }
}

class InstResult {
    StructDef[] structs;
    FunctionDefNode[] fns;
    bool done;
}

class Module {
    bool hasStd;
    string name;
    EnumDef[] enums;
    string[] imports;
    StructDef[] structs;
    FunctionDefNode[] functions;
    string[] headers;
    DeclNode[] globals;
}

class ForNode : ASTNode {
    ASTNode init, step;
    ExprNode cond;
    ASTNode[] body;
    this(ASTNode init, ExprNode cond, ASTNode step, ASTNode[] body) {
        this.init = init; this.cond = cond; this.step = step; this.body = body;
    }
    override string toC() {
        string a = init ? init.toC()[0 .. $-1] : "";
        string b = cond ? cond.toC() : "";
        string c = step ? step.toC()[0 .. $-1] : "";
        return "for (" ~ a ~ "; " ~ b ~ "; " ~ c ~ ") " ~ blockToC(body);
    }
}

class CaseNode : ASTNode {
    string label;
    ASTNode[] body;
    this(string label, ASTNode[] body) { this.label = label; this.body = body; }
    override string toC() { return label ~ ": " ~ blockToC(body); }
}

class SwitchNode : ASTNode {
    ExprNode value;
    ASTNode[] cases;
    this(ExprNode value, ASTNode[] cases) { this.value = value; this.cases = cases; }
    override string toC() { return "switch (" ~ value.toC() ~ ") " ~ blockToC(cases); }
}

class ArrayNewNode : ExprNode {
    ExprNode size, fill;
    this(string type, ExprNode size, ExprNode fill) { this.type = type; this.size = size; this.fill = fill; }
    override string toC() {
        string a = "act_" ~ arrName(elemType(type)) ~ "_arr";
        return "({ int act_n = " ~ size.toC() ~ "; act_check_size(act_n); " ~ a ~ "* act_a = " ~ a ~
            "_of(0, 0); if (act_n > 0) { act_a->data = act_check(ACT_ALLOC((size_t)act_n * sizeof *act_a->data)); act_a->capacity = act_n; } for (int act_i = 0; act_i < act_n; act_i++) " ~ a ~ "_push(act_a, " ~ fill.toC() ~ "); act_a; })";
    }
}

class FreeNode : ASTNode {
    ExprNode target;
    this(ExprNode target) { this.target = target; }
    override string toC() {
        if (isArray(target.type)) return "act_" ~ arrName(elemType(target.type)) ~ "_arr_free(" ~ target.toC() ~ ");";
        return "ACT_FREE(" ~ target.toC() ~ ");\n" ~ target.toC() ~ " = 0;";
    }
}

class CastNode : ExprNode {
    ExprNode expr;
    this(string type, ExprNode expr) { this.type = type; this.expr = expr; }
    override string toC() {
        if (type == "bool") return "((" ~ expr.toC() ~ ") != 0)";
        return "((" ~ cType(type) ~ ")(" ~ expr.toC() ~ "))";
    }
}

class TernaryNode : ExprNode {
    ExprNode cond, a, b;
    this(ExprNode cond, ExprNode a, ExprNode b, string type) { this.cond = cond; this.a = a; this.b = b; this.type = type; }
    override string toC() { return "(" ~ cond.toC() ~ " ? " ~ a.toC() ~ " : " ~ b.toC() ~ ")"; }
}

class StrIndexNode : ExprNode {
    ExprNode str, index;
    this(ExprNode str, ExprNode index) { this.str = str; this.index = index; this.type = "char"; }
    override string toC() { return "act_str_at(" ~ str.toC() ~ ", " ~ index.toC() ~ ")"; }
}

class FuncRefNode : ExprNode {
    string cname;
    this(string cname, string type) { this.cname = cname; this.type = type; }
    override string toC() { return cname; }
}

class CallValueNode : CallNode {
    ExprNode fn;
    this(ExprNode fn, ExprNode[] args, string type) { super("", args, type); this.fn = fn; }
    override string toC() {
        string res = "(" ~ fn.toC() ~ ")(";
        foreach (i, a; args) res ~= (i > 0 ? ", " : "") ~ a.toC();
        return res ~ ")";
    }
}

class EmptyNode : ASTNode {
    override string toC() { return ""; }
}

class BlockNode : ASTNode {
    ASTNode[] body;
    this(ASTNode[] body) { this.body = body; }
    override string toC() { return blockToC(body); }
}

class JumpNode : ASTNode {
    ASTNode[] defers;
    string word;
    this(ASTNode[] defers, string word) { this.defers = defers; this.word = word; }
    override string toC() {
        if (defers.length == 0) return word ~ ";";
        string run;
        foreach (d; defers) run ~= d.toC() ~ " ";
        return "{ " ~ run ~ word ~ "; }";
    }
}

class ThrowNode : ASTNode {
    ExprNode msg;
    this(ExprNode msg) { this.msg = msg; }
    override string toC() { return "act_throw(" ~ msg.toC() ~ ");"; }
}

class AssertNode : ASTNode {
    ExprNode cond, msg;
    string file;
    size_t line;
    this(ExprNode cond, ExprNode msg, string file, size_t line) { this.cond = cond; this.msg = msg; this.file = file; this.line = line; }
    override string toC() {
        string where = "\"Assertion failed in " ~ file ~ ", line " ~ to!string(line);
        if (msg) return "if (!(" ~ cond.toC() ~ ")) act_throwf(" ~ where ~ ": %s\", " ~ msg.toC() ~ ");";
        return "if (!(" ~ cond.toC() ~ ")) act_throw(" ~ where ~ "\");";
    }
}

class TryNode : ASTNode {
    int id;
    ASTNode[] body, handler;
    string name;
    VarInfo info;
    this(int id, ASTNode[] body, string name, VarInfo info, ASTNode[] handler) {
        this.id = id; this.body = body; this.name = name; this.info = info; this.handler = handler;
    }
    override string toC() {
        string t = "act_t" ~ to!string(id);
        string value = "act_concat(\"\", act_error_msg)";
        string decl = info.boxed ? boxToC(name, "string", value) : "const char* u_" ~ name ~ " = " ~ value ~ ";";
        return "{\n    act_try " ~ t ~ ";\n    " ~ t ~ ".prev = act_try_top;\n    act_try_top = &" ~ t ~ ";\n    if (setjmp(" ~ t ~
            ".buf) == 0) " ~ blockToC(body).replace("\n", "\n    ") ~ " else {\n        act_try_top = " ~ t ~ ".prev;\n        " ~ decl ~
            "\n        " ~ blockToC(handler).replace("\n", "\n        ") ~ "\n    }\n}";
    }
}

class ScanPiece {
    string kind;
    string text;
    ExprNode target;
    int width;
    int base;
}

class ScanfNode : ExprNode {
    ScanPiece[] pieces;
    this(ScanPiece[] pieces) { this.pieces = pieces; this.type = "int"; }
    override string toC() {
        string code = "({ int act_n = 0, act_r = 1; do { ";
        foreach (p; pieces) {
            switch (p.kind) {
                case "ws": code ~= "act_skip_ws(); "; break;
                case "lit": code ~= "if (!act_expect(" ~ p.text ~ ")) { act_r = 0; break; } "; break;
                case "int":
                    code ~= "{ long long act_v; act_r = act_scan_long(&act_v); if (act_r <= 0) break; " ~
                        p.target.toC() ~ " = (" ~ cType(p.target.type) ~ ")act_v; act_n++; } ";
                    break;
                case "uint":
                    code ~= "{ unsigned long long act_v; act_r = act_scan_ulong(" ~ to!string(p.base) ~ ", &act_v); if (act_r <= 0) break; " ~
                        p.target.toC() ~ " = (" ~ cType(p.target.type) ~ ")act_v; act_n++; } ";
                    break;
                case "float":
                    code ~= "{ double act_v; act_r = act_scan_double(&act_v); if (act_r <= 0) break; " ~
                        p.target.toC() ~ " = act_v; act_n++; } ";
                    break;
                case "word":
                    code ~= "{ const char* act_v; act_r = act_scan_word(" ~ to!string(p.width) ~ ", &act_v); if (act_r <= 0) break; " ~
                        p.target.toC() ~ " = act_v; act_n++; } ";
                    break;
                default:
                    code ~= "{ char act_v; act_r = act_scan_char(&act_v); if (act_r <= 0) break; " ~
                        p.target.toC() ~ " = (" ~ cType(p.target.type) ~ ")act_v; act_n++; } ";
            }
        }
        return code ~ "} while (0); (act_n == 0 && act_r < 0) ? -1 : act_n; })";
    }
}

class AddrNode : ExprNode {
    ExprNode inner;
    this(ExprNode inner) { this.inner = inner; this.type = inner.type ~ "*"; }
    override string toC() { return "(&(" ~ inner.toC() ~ "))"; }
}

class TempReceiverNode : CallNode {
    ExprNode receiver;
    ExprNode call;
    this(ExprNode receiver, ExprNode call) { super("", null, call.type); this.receiver = receiver; this.call = call; }
    override string toC() {
        return "({ " ~ cType(receiver.type) ~ " act_self = " ~ receiver.toC() ~ "; " ~ call.toC() ~ "; })";
    }
}
