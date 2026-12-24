import std.stdio;
import std.file;
import std.path;
import std.process;
import std.string;
import core.stdc.stdlib : exit;

/*

main.d - Main orchestrator of the ACT transpiler.. 

Does the following:
1. Parses command line arguments.
2. Reads the input file(s).
3. Tokenizes the input using the lexer.
4. Parses the tokens into an AST using the parser.
5. Generates C code from the AST using the codegen.
6. Calls GCC to compile

Does NOT do the following:
1. ask for your ID
2. ask for your social security number
3. Bake you a cake (it was a lie anyways.)

(C) 2026 Voblit McVoblit.

*/ 


import lexer;
import parser;
import codegen;
import ast;

enum RESET   = "\033[0m";
enum RED     = "\033[31m";
enum GREEN   = "\033[32m";
enum YELLOW  = "\033[33m";
enum CYAN    = "\033[36m";

void main(string[] args) {
    bool customName = false;
    bool onlyC = false;
    bool multi = false;
    bool isWizard = false;
    bool runAfter = false;
    string[] files;
    string[] progArgs;
    string[] gccArgs;

    string ver = "1.3.0";
//uptade notes: made it faster with a squeezer, made gcc optimize it more, and overhauled gerry.


    foreach (arg; args[1 .. $]) {
        if (runAfter && !multi && files.length) progArgs ~= arg;
        else if (arg.startsWith("-l") || arg.endsWith(".c")) gccArgs ~= arg;
        else if (arg == "--only-c") onlyC = true;
        else if (arg == "--multi") multi = true;
        else if (arg == "--wizard") isWizard = true;
        else if (arg == "--run") runAfter = true;
	//note, this is basically just a boolean, I'm too lazy to make it right
	else if (arg == "--customName") customName = true;
        else files ~= arg;
    }

    if (isWizard || files.length == 0) {
        writeln(GREEN ~ `
   ###     #####  #######
  #   #   #     #    #
 #     #  #          #
 #######  #          #
 #     #  #     #    #
 #     #   #####     #
    ` ~ RESET);
        writeln(YELLOW ~ "Another (to-)C Transpiler" ~ RESET);
        writeln("Written by Voblit McVoblit (2026)");
        writefln("version %s", ver);
        write(CYAN ~ "file(s)?: " ~ RESET);
        string input = readln().strip();
        if (input.length == 0) return;

        files = input.split();

        write(CYAN ~ "compile to c only? (y): " ~ RESET);
        string ans = readln().strip().toLower();
        if (ans == "y" || ans == "yes") onlyC = true;
	write(CYAN ~ "custom file output name? if no, it defaults to a.out or a.exe (y):" ~ RESET);
	ans = readln().strip.toLower();
	if (ans == "y" || ans == "yes") customName = true;
    }

    if (!multi && files.length > 1) {
        files = files[0 .. 1];
    }

    bool failed = false;
    foreach (inFile; files) {
        string built = runPipeline(inFile, onlyC, customName, gccArgs);
        if (built is null) failed = true;
        else if (runAfter && !onlyC) wait(spawnProcess([built] ~ progArgs));
    }
    if (failed) exit(1);
}

bool hasGC(string buildDir) {
    string probe = buildPath(buildDir, "gc_probe.c");
    std.file.write(probe, "#include <gc.h>\nint main(void) { GC_INIT(); return 0; }\n");
    try return execute(["gcc", probe, "-o", probe ~ ".out", "-lgc"]).status == 0;
    catch (Exception e) return false;
}

struct Source {
    string name, file;
    Token[] tokens;
}

void processImports(string modName, string file, string sourceDir, ref Source[] order, ref bool[string] processed) {
    Token[] tokens;
    try tokens = new Lexer(readText(file)).tokenize();
    catch (Exception e) throw new Exception(baseName(file) ~ ": " ~ e.msg);

    processed[modName] = false;
    foreach (i, t; tokens) {
        if (t.type != TokenType.KwImport || tokens[i+1].type != TokenType.Identifier) continue;
        string name = tokens[i+1].value;
        if (name == "std") continue;
        if (name in processed) {
            if (!processed[name]) throw new Exception("Modules import each other in a circle: " ~ name);
            continue;
        }
        string path = buildPath(sourceDir, name ~ ".act");
        if (!exists(path)) throw new Exception("Can't find module " ~ path);
        if (name == "act_runtime") throw new Exception("'act_runtime' is a reserved name");
        processImports(name, path, sourceDir, order, processed);
    }
    processed[modName] = true;
    order ~= Source(modName, file, tokens);
}

Module[] parseAll(Source[] sources) {
    auto ctx = new Context();
    Module[] parseOnce() {
        ctx.structs.clear();
        ctx.structOwner.clear();
        ctx.enumOwner.clear();
        ctx.instResults.clear();
        ctx.merged.clear();
        ctx.instDepth = 0;
        ctx.enums.clear();
        ctx.globals.clear();
        ctx.externs.clear();
        Module[] mods;
        foreach (s; sources) {
            try {
                auto p = new Parser(s.tokens, s.name, ctx);
                p.fileName = baseName(s.file);
                mods ~= p.parseModule();
            }
            catch (Exception e) throw new Exception(baseName(s.file) ~ ": " ~ e.msg);
        }
        return mods;
    }
    while (true) {
        auto before = ctx.returnTypes.dup;
        auto count = ctx.paramTypes.length;
        parseOnce();
        if (ctx.returnTypes == before && ctx.paramTypes.length == count) break;
    }
    ctx.finalPass = true;
    return parseOnce();
}

string runPipeline(string inFile, bool onlyC, bool customName, string[] gccArgs) {
    if (!exists(inFile)) {
        stderr.writeln(RED ~ "Error: Input file '" ~ inFile ~ "' does not exist." ~ RESET);
        return null;
    }

    string appName = stripExtension(baseName(inFile));
    string currentDir = getcwd();
    string sourceDir = dirName(absolutePath(inFile));
    string buildDir = buildPath(currentDir, "build");
    string outDir = onlyC ? currentDir : buildDir;
    string cOutFile = buildPath(outDir, appName ~ ".c");
    string total = onlyC ? "1" : "4";

    try {
        writeln(CYAN ~ "[1/" ~ total ~ "] Transpiling " ~ inFile ~ " -> " ~ cOutFile ~ "..." ~ RESET);

        Source[] sources;
        bool[string] processed;
        resetRegistries();
        processImports("", inFile, sourceDir, sources, processed);

        auto generator = new CCodegen(appName);
        generator.generate(parseAll(sources));

        mkdirRecurse(outDir);
        foreach (name, code; generator.files) std.file.write(buildPath(outDir, name), squeeze(code));

        if (onlyC) {
            writeln(GREEN ~ "[Success] Output native C file: " ~ buildPath(currentDir, cOutFile) ~ RESET);
            return cOutFile;
        }
	string binName;
	if(customName) {
        binName = appName;
        version(Windows) binName ~= ".exe";
	}
	else {
	version(linux) binName = "a.out";
	version(Windows) binName = "a.exe";
	}
        string builtBinary = buildPath(buildDir, binName);
        string rootBinary = buildPath(currentDir, binName);

        writeln(CYAN ~ "[2/4] Invoking GCC for " ~ appName ~ "..." ~ RESET);
        string[] cmd = ["gcc", "-std=gnu11", "-O2", "-flto", "-s", "-fwrapv", "-fsigned-char","-o",builtBinary];
        foreach (name; generator.files.keys)
            if (name.endsWith(".c")) cmd ~= buildPath(buildDir, name);
        if (generator.needsGC && hasGC(buildDir)) cmd ~= ["-DACT_GC", "-lgc"];
        else if (generator.needsGC) writeln(YELLOW ~ "warn: there is no garbage collector, so only expect memory cleared once the program exits. Go ahead and use free or download Boehm GC" ~ RESET);
        cmd ~= ["-I", sourceDir] ~ gccArgs ~ "-lm";
        auto pid = spawnProcess(cmd);
        if (wait(pid) != 0) {
            stderr.writeln(RED ~ "Error: GCC compilation failed!" ~ RESET);
            return null;
        }

        writeln(CYAN ~ "[3/4] Copying " ~ binName ~ " back to here..." ~ RESET);
        copy(builtBinary, rootBinary);

        // i made it specifiy linux so that people on macOS cannot use this at all!
        version(linux) setAttributes(rootBinary, getAttributes(builtBinary));
        remove(builtBinary);
        writeln(GREEN ~ "[4/4] Yippe! Final output: " ~ rootBinary ~ RESET);
        return rootBinary;
    } catch (Exception e) {
        stderr.writeln(RED ~ "Uh oh: Transpilation failed: " ~ e.msg ~ RESET);
        return null;
    }
}

version (WASI)
{
    int spawnProcess(const(char[])[] args)
    {
        throw new Exception("Running programs isn't available in the browser");
    }

    int wait(int pid) { return 1; }

    auto execute(const(char[])[] args)
    {
        static struct Result { int status; string output; }
        return Result(1, "");
    }
}