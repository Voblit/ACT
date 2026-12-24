module codegen;
/*
codegen.d - ACT Code Generator.

(C) 2026 Voblit McVoblit.

yeah
*/
import ast;
import std.array;
import std.algorithm : canFind;
import std.regex : regex, matchFirst;
import std.string : toUpper, strip, startsWith, endsWith;
import std.algorithm : sort;

class CCodegen {
    string[string] files;
    bool needsGC;
    private string appName;

    this(string appName) { this.appName = appName; }

    private string arrayCode(string n, string t, string used) {
        string a = "act_" ~ n ~ "_arr";
        if (!used.canFind(a)) return "";
        bool slice = used.canFind(a ~ "_slice(");
        bool of = slice || used.canFind(a ~ "_of(");
        bool push = of || used.canFind(a ~ "_push(");
        bool at = used.canFind(a ~ "_at(");
        bool freeOp = used.canFind(a ~ "_free(");

        string res = "typedef struct " ~ a ~ " " ~ a ~ ";\n" ~
            "struct " ~ a ~ " { " ~ t ~ "* data; int length, capacity; };\n";
        if (push) res ~= "static inline void " ~ a ~ "_push(" ~ a ~ "* a, " ~ t ~ " v) {
    if (a->length == a->capacity) {
        a->capacity = a->capacity ? a->capacity * 2 : 8;
        a->data = act_check(ACT_REALLOC(a->data, a->capacity * sizeof(" ~ t ~ ")));
    }
    a->data[a->length++] = v;
}\n";
        if (of) res ~= "static inline " ~ a ~ "* " ~ a ~ "_of(int n, " ~ t ~ " const* items) {
    " ~ a ~ "* a = act_check(ACT_ALLOC(sizeof *a));
    a->data = 0; a->length = a->capacity = n;
    if (n > 0) {
        a->data = act_check(ACT_ALLOC(n * sizeof(" ~ t ~ ")));
        memcpy(a->data, items, n * sizeof(" ~ t ~ "));
    }
    return a;
}\n";
        if (slice) res ~= "static inline " ~ a ~ "* " ~ a ~ "_slice(" ~ a ~ "* a, int lo, int hi) {
    act_check_slice(lo, hi, a->length);
    return " ~ a ~ "_of(hi - lo, hi > lo ? a->data + lo : 0);
}\n";
        if (freeOp) res ~= "static inline void " ~ a ~ "_free(" ~ a ~ "* a) {
    if (a) { ACT_FREE(a->data); a->data = 0; a->length = a->capacity = 0; }
}\n";
        if (at) res ~= "static inline " ~ t ~ "* " ~ a ~ "_at(" ~ a ~ "* a, int i) {
    if (i < 0 || i >= a->length) act_throwf(\"Index %d is outside an array of length %d\", i, a->length);
    return &a->data[i];
}\n";
        return res;
    }

    private string runtime(string used, string basicArrays) {
        string[] helpers;
        void need(string name, string code) {
            if (!used.canFind(name ~ "(")) return;
            helpers = code ~ helpers;
            used ~= code;
        }

        bool hasTry = used.canFind("setjmp(");
        string late;
        if (used.canFind("act_split(")) {
            late = q"C
static inline act_string_arr* act_split(const char* s, const char* sep) {
    size_t n = strlen(sep);
    if (n == 0) act_throw("std::split needs a separator");
    act_string_arr* parts = act_string_arr_of(0, 0);
    for (;;) {
        const char* end = strstr(s, sep);
        size_t len = end ? (size_t)(end - s) : strlen(s);
        char* part = act_check(ACT_ALLOC(len + 1));
        memcpy(part, s, len);
        part[len] = 0;
        act_string_arr_push(parts, part);
        if (!end) return parts;
        s = end + n;
    }
}
C";
            used ~= late;
        }

        need("act_scan_char", q"C
static inline int act_scan_char(char* out) {
    int c = getchar();
    if (c == EOF) return -1;
    *out = (char)c;
    return 1;
}
C");
        need("act_scan_word", q"C
static inline int act_scan_word(int width, const char** out) {
    if (!act_skip_ws()) return -1;
    size_t len = 0, cap = 32;
    char* buf = act_check(ACT_ALLOC(cap));
    int c = getchar();
    while (c != EOF && !isspace(c) && (width <= 0 || (int)len < width)) {
        if (len + 1 >= cap) buf = act_check(ACT_REALLOC(buf, cap *= 2));
        buf[len++] = (char)c;
        c = getchar();
    }
    if (c != EOF) ungetc(c, stdin);
    buf[len] = 0;
    *out = buf;
    return 1;
}
C");
        need("act_scan_double", q"C
static inline int act_scan_double(double* out) {
    if (!act_skip_ws()) return -1;
    char buf[64];
    int n = 0, c = getchar();
    while (c != EOF && (isdigit(c) || c == '+' || c == '-' || c == '.' || c == 'e' || c == 'E') && n < 62) {
        buf[n++] = (char)c;
        c = getchar();
    }
    if (c != EOF) ungetc(c, stdin);
    buf[n] = 0;
    char* end;
    *out = strtod(buf, &end);
    return (n > 0 && end != buf) ? 1 : 0;
}
C");
        need("act_scan_ulong", q"C
static inline int act_scan_ulong(int base, unsigned long long* out) {
    if (!act_skip_ws()) return -1;
    char buf[70];
    int n = 0, c = getchar();
    while (c != EOF && (base == 16 ? isxdigit(c) : isdigit(c)) && n < 66) {
        buf[n++] = (char)c;
        c = getchar();
    }
    if (c != EOF) ungetc(c, stdin);
    buf[n] = 0;
    if (n == 0) return 0;
    *out = strtoull(buf, 0, base);
    return 1;
}
C");
        need("act_scan_long", q"C
static inline int act_scan_long(long long* out) {
    if (!act_skip_ws()) return -1;
    char buf[70];
    int n = 0, c = getchar();
    if (c == '+' || c == '-') { buf[n++] = (char)c; c = getchar(); }
    while (c != EOF && isdigit(c) && n < 66) {
        buf[n++] = (char)c;
        c = getchar();
    }
    if (c != EOF) ungetc(c, stdin);
    buf[n] = 0;
    if (n == 0 || !isdigit((unsigned char)buf[n - 1])) return 0;
    *out = strtoll(buf, 0, 10);
    return 1;
}
C");
        need("act_expect", q"C
static inline int act_expect(int want) {
    int c = getchar();
    if (c == want) return 1;
    if (c != EOF) ungetc(c, stdin);
    return 0;
}
C");
        need("act_skip_ws", q"C
static inline int act_skip_ws(void) {
    int c;
    do { c = getchar(); } while (c != EOF && isspace(c));
    if (c == EOF) return 0;
    ungetc(c, stdin);
    return 1;
}
C");
        need("act_read_long", "static inline long long act_read_long(void) { return act_to_long(act_read_string()); }\n");
        need("act_read_float", "static inline double act_read_float(void) { return atof(act_read_string()); }\n");
        need("act_read_int", "static inline int act_read_int(void) { return atoi(act_read_string()); }\n");
        need("act_read_string", q"C
static inline const char* act_read_string(void) {
    size_t len = 0, cap = 64;
    char* buf = act_check(ACT_ALLOC(cap));
    int c;
    fflush(stdout);
    while ((c = getchar()) != EOF && c != '\n') {
        if (len + 1 >= cap) buf = act_check(ACT_REALLOC(buf, cap *= 2));
        buf[len++] = (char)c;
    }
    buf[len] = 0;
    return buf;
}
C");
        need("act_str_slice", q"C
static inline const char* act_str_slice(const char* s, int lo, int hi) {
    act_check_slice(lo, hi, (int)strlen(s));
    char* r = act_check(ACT_ALLOC(hi - lo + 1));
    memcpy(r, s + lo, hi - lo);
    r[hi - lo] = 0;
    return r;
}
C");
        need("act_concat", q"C
static inline const char* act_concat(const char* a, const char* b) {
    size_t la = strlen(a), lb = strlen(b);
    char* r = act_check(ACT_ALLOC(la + lb + 1));
    memcpy(r, a, la);
    memcpy(r + la, b, lb + 1);
    return r;
}
C");
        need("act_to_long", "static inline long long act_to_long(const char* s) { return strtoll(s, 0, 10); }\n");
        need("act_str_at", q"C
static inline char act_str_at(const char* s, int i) {
    int n = (int)strlen(s);
    if (i < 0 || i >= n) act_throwf("Index %d is outside a string of length %d", i, n);
    return s[i];
}
C");
        need("act_char_to_string", q"C
static inline const char* act_char_to_string(char c) {
    char* r = act_check(ACT_ALLOC(2));
    r[0] = c; r[1] = 0;
    return r;
}
C");
        need("act_bool_to_string", "static inline const char* act_bool_to_string(bool b) { return b ? \"true\" : \"false\"; }\n");
        need("act_long_to_string", q"C
static inline const char* act_long_to_string(long long v) {
    char* r = act_check(ACT_ALLOC(32));
    snprintf(r, 32, "%lld", v);
    return r;
}
C");
        need("act_ulong_to_string", q"C
static inline const char* act_ulong_to_string(unsigned long long v) {
    char* r = act_check(ACT_ALLOC(32));
    snprintf(r, 32, "%llu", v);
    return r;
}
C");
        need("act_upper", q"C
static inline const char* act_upper(const char* s) {
    size_t n = strlen(s);
    char* r = act_check(ACT_ALLOC(n + 1));
    for (size_t i = 0; i <= n; i++) r[i] = (char)toupper((unsigned char)s[i]);
    return r;
}
C");
        need("act_lower", q"C
static inline const char* act_lower(const char* s) {
    size_t n = strlen(s);
    char* r = act_check(ACT_ALLOC(n + 1));
    for (size_t i = 0; i <= n; i++) r[i] = (char)tolower((unsigned char)s[i]);
    return r;
}
C");
        need("act_trim", q"C
static inline const char* act_trim(const char* s) {
    while (*s && isspace((unsigned char)*s)) s++;
    size_t n = strlen(s);
    while (n > 0 && isspace((unsigned char)s[n - 1])) n--;
    char* r = act_check(ACT_ALLOC(n + 1));
    memcpy(r, s, n);
    r[n] = 0;
    return r;
}
C");
        need("act_replace", q"C
static inline const char* act_replace(const char* s, const char* from, const char* to) {
    size_t lf = strlen(from), lt = strlen(to), count = 0;
    if (lf == 0) return s;
    for (const char* p = s; (p = strstr(p, from)); p += lf) count++;
    char* r = act_check(ACT_ALLOC(strlen(s) + count * (lt > lf ? lt - lf : 0) + 1));
    char* out = r;
    const char* p;
    while ((p = strstr(s, from))) {
        memcpy(out, s, (size_t)(p - s)); out += p - s;
        memcpy(out, to, lt); out += lt;
        s = p + lf;
    }
    strcpy(out, s);
    return r;
}
C");
        need("act_starts_with", "static inline bool act_starts_with(const char* s, const char* p) { return strncmp(s, p, strlen(p)) == 0; }\n");
        need("act_ends_with", q"C
static inline bool act_ends_with(const char* s, const char* p) {
    size_t ls = strlen(s), lp = strlen(p);
    return lp <= ls && strcmp(s + ls - lp, p) == 0;
}
C");
        need("act_contains", "static inline bool act_contains(const char* s, const char* p) { return strstr(s, p) != 0; }\n");
        need("act_to_int", "static inline int act_to_int(const char* s) { return atoi(s); }\n");
        need("act_to_float", "static inline double act_to_float(const char* s) { return atof(s); }\n");
        need("act_find", q"C
static inline int act_find(const char* s, const char* part) {
    const char* at = strstr(s, part);
    return at ? (int)(at - s) : -1;
}
C");
        need("act_int_to_string", q"C
static inline const char* act_int_to_string(int v) {
    char* r = act_check(ACT_ALLOC(32));
    snprintf(r, 32, "%d", v);
    return r;
}
C");
        need("act_float_to_string", q"C
static inline const char* act_float_to_string(double v) {
    char* r = act_check(ACT_ALLOC(32));
    snprintf(r, 32, "%g", v);
    return r;
}
C");
        need("act_read_file", q"C
static inline const char* act_read_file(const char* path) {
    FILE* f = fopen(path, "rb");
    if (!f) act_throwf("Can't read file %s", path);
    size_t len = 0, cap = 1024, got;
    char* buf = act_check(ACT_ALLOC(cap));
    while ((got = fread(buf + len, 1, cap - len - 1, f)) > 0) {
        len += got;
        if (len + 1 >= cap) buf = act_check(ACT_REALLOC(buf, cap *= 2));
    }
    fclose(f);
    buf[len] = 0;
    return buf;
}
C");
        need("act_write_file", q"C
static inline bool act_write_file(const char* path, const char* text) {
    FILE* f = fopen(path, "wb");
    if (!f) return false;
    bool ok = fputs(text, f) >= 0;
    return fclose(f) == 0 && ok;
}
C");
        need("act_append_file", q"C
static inline bool act_append_file(const char* path, const char* text) {
    FILE* f = fopen(path, "ab");
    if (!f) return false;
    bool ok = fputs(text, f) >= 0;
    return fclose(f) == 0 && ok;
}
C");
        need("act_exists", q"C
static inline bool act_exists(const char* path) {
    FILE* f = fopen(path, "rb");
    if (f) fclose(f);
    return f != 0;
}
C");
        need("ACT_NN", "#define ACT_NN(p) ({ __typeof__(p) act_t = (p); if (!act_t) act_throw(\"Null pointer\"); act_t; })\n");
        need("act_shr", "#define act_shr(a, b) ({ __typeof__((a) + 0) act_x = (a); long long act_y = (b); if (act_y < 0 || act_y >= (long long)(sizeof act_x * 8)) act_throw(\"Shift out of range\"); act_x >> act_y; })\n");
        need("act_shl", "#define act_shl(a, b) ({ __typeof__((a) + 0) act_x = (a); long long act_y = (b); if (act_y < 0 || act_y >= (long long)(sizeof act_x * 8)) act_throw(\"Shift out of range\"); (__typeof__(act_x))((unsigned long long)act_x << act_y); })\n");
        need("act_mod", "#define act_mod(a, b) ({ __typeof__(a) act_x = (a); __typeof__(b) act_y = (b); if (!act_y) act_throw(\"Division by zero\"); ((__typeof__(act_y))-1 < 0 && act_y == -1) ? (__typeof__(act_x % act_y))0 : act_x % act_y; })\n");
        need("act_div", "#define act_div(a, b) ({ __typeof__(a) act_x = (a); __typeof__(b) act_y = (b); if (!act_y) act_throw(\"Division by zero\"); ((__typeof__(act_y))-1 < 0 && act_y == -1) ? (__typeof__(act_x / act_y))(0ULL - (unsigned long long)act_x) : act_x / act_y; })\n");
        need("act_check_size", q"C
static inline void act_check_size(int n) {
    if (n < 0) act_throwf("An array can't have a negative size (%d)", n);
}
C");
        need("act_check_slice", q"C
static inline void act_check_slice(int lo, int hi, int length) {
    if (lo < 0 || hi < lo || hi > length) act_throwf("Slice %d..%d does not fit a length of %d", lo, hi, length);
}
C");
        need("act_throwf", !hasTry ? q"C
static __attribute__((noinline, cold, noreturn)) void act_throwf(const char* fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    fputs("Error: ", stderr);
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    exit(1);
}
C" : q"C
static __attribute__((noinline, cold, noreturn)) void act_throwf(const char* fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(act_error_buf, sizeof act_error_buf, fmt, ap);
    va_end(ap);
    act_throw(act_error_buf);
}
C");
        need("act_throw", !hasTry ? q"C
static __attribute__((noinline, cold, noreturn)) void act_throw(const char* msg) {
    fprintf(stderr, "Error: %s\n", msg);
    exit(1);
}
C" : q"C
typedef struct act_try act_try;
struct act_try { jmp_buf buf; act_try* prev; };
extern act_try* act_try_top;
extern const char* act_error_msg;
extern char act_error_buf[256];
static __attribute__((noinline, cold, noreturn)) void act_throw(const char* msg) {
    if (!act_try_top) {
        fprintf(stderr, "Error: %s\n", msg);
        exit(1);
    }
    act_error_msg = msg;
    longjmp(act_try_top->buf, 1);
}
C");
        need("act_check", q"C
static inline void* act_check(void* p) {
    if (!p) { fputs("Out of memory\n", stderr); exit(1); }
    return p;
}
C");

        needsGC = used.canFind("ACT_ALLOC(") || used.canFind("ACT_REALLOC(") || used.canFind("ACT_FREE(");
        string alloc;
        if (needsGC) {
            string gc = "#include <gc.h>\n#define ACT_INIT() GC_INIT()\n", plain = "#define ACT_INIT() ((void)0)\n";
            void macro_(string name, string args, string gcCall, string plainCall) {
                if (!used.canFind(name ~ "(")) return;
                gc ~= "#define " ~ name ~ args ~ " " ~ gcCall ~ args ~ "\n";
                plain ~= "#define " ~ name ~ args ~ " " ~ plainCall ~ args ~ "\n";
            }
            macro_("ACT_ALLOC", "(n)", "GC_MALLOC", "malloc");
            macro_("ACT_REALLOC", "(p, n)", "GC_REALLOC", "realloc");
            macro_("ACT_FREE", "(p)", "GC_FREE", "free");
            alloc = "#ifdef ACT_GC\n" ~ gc ~ "#else\n" ~ plain ~ "#endif\n";
        }
        used ~= alloc;

        string includes;
        if (["printf(", "fputs(", "getchar(", "fflush(", "fopen("].canFindAny(used)) includes ~= "#include <stdio.h>\n";
        if (["exit(", "malloc", "atoi(", "atof(", "system(", "strtoll(", "strtoull(", "strtod("].canFindAny(used)) includes ~= "#include <stdlib.h>\n";
        if (["sqrt("].canFindAny(used)) includes ~= "#include <math.h>\n";
        if (["strlen(", "strcmp(", "memcpy(", "strstr(", "strncmp(", "strcpy("].canFindAny(used)) includes ~= "#include <string.h>\n";
        if (["toupper(", "tolower(", "isspace(", "isdigit(", "isxdigit("].canFindAny(used)) includes ~= "#include <ctype.h>\n";
        if (["setjmp(", "jmp_buf"].canFindAny(used)) includes ~= "#include <setjmp.h>\n";
        if (["va_list"].canFindAny(used)) includes ~= "#include <stdarg.h>\n";
        if (!matchFirst(used, regex(`\b(bool|true|false)\b`)).empty) includes ~= "#include <stdbool.h>\n";

        return includes ~ alloc ~ helpers.join("") ~ basicArrays ~ late;
    }

    private string arrayBase(string n) {
        while (true) {
            if (n.endsWith("_arr") || n.endsWith("_ptr")) n = n[0 .. $-4];
            else return n;
        }
    }

    private int arrayDepth(string n) {
        int d = 0;
        while (n.endsWith("_arr") || n.endsWith("_ptr")) { n = n[0 .. $-4]; d++; }
        return d;
    }

    private string assign(DeclNode g) { return g.info.cname ~ " = " ~ g.expr.toC() ~ ";"; }
    private string declaration(DeclNode g) { return cType(g.expr.type) ~ " " ~ g.info.cname ~ ";"; }

    void generate(Module[] modules) {
        bool hasMain = false;
        string used;
        string[] startup, inits, headers;
        foreach (mod; modules) {
            if (mod.name.length && mod.globals.length) {
                startup ~= "act_init_" ~ mod.name ~ "();";
                inits ~= "void act_init_" ~ mod.name ~ "(void);";
            } else {
                foreach (g; mod.globals) startup ~= assign(g);
            }
            foreach (g; mod.globals) used ~= declaration(g) ~ "\n" ~ assign(g) ~ "\n";
            foreach (h; mod.headers) if (!headers.canFind(h)) headers ~= h;
        }
        foreach (mod; modules) {
            foreach (s; mod.structs) used ~= s.toC() ~ "\n";
            foreach (fn; mod.functions) {
                if (fn.name == "main") { hasMain = true; fn.startup = startup; }
                used ~= fn.toC() ~ "\n";
            }
        }
        if (!hasMain) throw new Exception("No main() function found");

        if (used.canFind("act_split(")) {
            arrayElems["string"] = "const char*";
            used ~= "\nact_string_arr_of( act_string_arr_push( act_string_arr\n";
        }
        string[] names = arrayElems.keys;
        names.sort!((a, b) => arrayDepth(a) > arrayDepth(b));
        string[string] arrayCodes;
        foreach (n; names) {
            string code = arrayCode(n, arrayElems[n], used);
            if (code.length) { arrayCodes[n] = code; used ~= code; }
        }
        names.sort!((a, b) => arrayDepth(a) < arrayDepth(b));

        string[string] structOwner;
        bool[string] instStructs;
        foreach (mod; modules) foreach (s; mod.structs) { structOwner[s.name] = mod.name; if (s.isInstance) instStructs[s.name] = true; }
        string basicArrays, enumArrays;
        string[][string] moduleArrays, instanceArrays;
        bool[string] seenForward;
        string[] forwards, enumDecls;
        foreach (n; names) {
            if (n !in arrayCodes) continue;
            string base = arrayBase(n);
            if (base.startsWith("s_")) {
                string sname = base[2 .. $];
                if (sname in instStructs)
                    instanceArrays[sname] ~= "#ifndef ACT_ARR_" ~ n ~ "\n#define ACT_ARR_" ~ n ~ "\n" ~ arrayCodes[n] ~ "#endif\n";
                else
                    moduleArrays[structOwner[sname]] ~= arrayCodes[n];
                forwards ~= "typedef struct act_" ~ n ~ "_arr act_" ~ n ~ "_arr;";
            } else if (base.startsWith("e_")) {
                enumArrays ~= arrayCodes[n];
            } else {
                basicArrays ~= arrayCodes[n];
            }
        }
        foreach (mod; modules) {
            foreach (e; mod.enums) enumDecls ~= e.toC();
            foreach (s; mod.structs) {
                if (s.name in seenForward) continue;
                seenForward[s.name] = true;
                forwards ~= "typedef " ~ s.keyword() ~ " s_" ~ s.name ~ " s_" ~ s.name ~ ";";
            }
        }
        string shared_ = runtime(used, basicArrays);
        string typeDecls = (enumDecls.join("\n") ~ "\n" ~ enumArrays ~ forwards.join("\n") ~ "\n" ~ fnTypedefs.join("\n")).strip();
        if (typeDecls.length) shared_ ~= typeDecls ~ "\n";
        bool single = modules.length == 1;
        string tryDefs = shared_.canFind("act_try_top") ? "act_try* act_try_top;\nconst char* act_error_msg;\nchar act_error_buf[256];" : "";

        foreach (mod; modules) {
            string name = mod.name.length ? mod.name : appName;

            string[] types;
            foreach (s; mod.structs) {
                types ~= s.toC();
                if (s.isInstance) if (auto ia = s.name in instanceArrays) types ~= *ia;
            }
            if (auto arrs = mod.name in moduleArrays) types ~= *arrs;

            string[] protos, bodies, staticProtos;
            foreach (fn; mod.functions) {
                if (fn.name != "main") (fn.isStatic && !single ? staticProtos : protos) ~= fn.signature() ~ ";";
                string code = fn.toC();
                if (!needsGC) code = code.replace("    ACT_INIT();\n", "");
                bodies ~= ["", code];
            }

            string[] includes;
            foreach (h; mod.headers) includes ~= "#include <" ~ h ~ ">";
            types = includes ~ types;

            if (single) {
                string[] out_;
                if (shared_.length) out_ ~= shared_;
                foreach (g; mod.globals) protos ~= declaration(g);
                if (tryDefs.length) protos ~= tryDefs;
                out_ ~= types ~ protos ~ bodies;
                files[name ~ ".c"] = out_.join("\n") ~ "\n";
                return;
            }

            string guard = "ACT_MOD_" ~ name.toUpper().replace("-", "_").replace(".", "_") ~ "_H";
            string[] h = ["#ifndef " ~ guard, "#define " ~ guard];
            if (shared_.length) h ~= "#include \"act_runtime.h\"";
            foreach (imp; mod.imports) h ~= "#include \"" ~ imp ~ ".h\"";
            foreach (g; mod.globals) h ~= "extern " ~ declaration(g);
            if (mod.name.length && mod.globals.length) {
                h ~= "void act_init_" ~ name ~ "(void);";
                string[] body;
                foreach (g; mod.globals) body ~= "    " ~ assign(g);
                bodies = ["", "void act_init_" ~ name ~ "(void) {"] ~ body ~ "}" ~ bodies;
            }
            bodies = staticProtos ~ bodies;
            foreach (g; mod.globals) bodies = declaration(g) ~ bodies;
            if (!mod.name.length) bodies = tryDefs ~ inits ~ bodies;
            h ~= types ~ protos ~ "#endif";
            files[name ~ ".h"] = h.join("\n") ~ "\n";
            files[name ~ ".c"] = (["#include \"" ~ name ~ ".h\""] ~ bodies).join("\n") ~ "\n";
        }
        if (shared_.length) files["act_runtime.h"] = "#ifndef ACT_RUNTIME_H\n#define ACT_RUNTIME_H\n" ~ shared_ ~ "#endif\n";
    }

}

private bool canFindAny(string[] needles, string text) {
    foreach (n; needles) if (text.canFind(n)) return true;
    return false;
}
string squeeze(string code) {
    import std.ascii : isAlphaNum;
    import std.string : splitLines;
    static bool word(char c) { return isAlphaNum(c) || c == '_'; }
    string res;
    foreach (raw; code.splitLines) {
        string line = raw.strip;
        if (!line.length) continue;
        if (line[0] == '#') { res ~= line ~ "\n"; continue; }
        char quote = 0, prev = 0;
        for (size_t i = 0; i < line.length; i++) {
            char c = line[i];
            if (quote) {
                if (c == '\\' && i + 1 < line.length) { res ~= c; c = line[++i]; }
                else if (c == quote) quote = 0;
            } else if (c == '"' || c == '\'') quote = c;
            else if (c == ' ') {
                char next = i + 1 < line.length ? line[i + 1] : 0;
                bool punct = "(){}[];,".canFind(prev) || "(){}[];,".canFind(next);
                bool oneWord = word(prev) != word(next) && prev != '.' && next != '.'
                    && !("eEpP".canFind(prev) && (next == '+' || next == '-'));
                if (punct || oneWord || next == ' ') continue;
            }
            res ~= c;
            prev = c;
        }
        res ~= "\n";
    }
    return res;
}
