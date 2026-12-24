 <p align="center">
<div align="center">

# ACT
 <img src="A.png" /> 

### Another (to-)C Transpiler

<img src="https://img.shields.io/badge/Written%20In-D-BA595E?logo=d" />
<img src="https://img.shields.io/badge/Source-ACT-6A5ACD" />
<img src="https://img.shields.io/badge/Target-C-00599C?logo=c&logoColor=white" />
<a href="https://github.com/Voblit/ACT">
  <img src="https://img.shields.io/github/languages/code-size/Voblit/ACT" />
</a>
<a href="https://github.com/Voblit/ACT/stargazers">
  <img src="https://img.shields.io/github/stars/Voblit/ACT" />
</a>
<a href="https://github.com/Voblit/ACT/releases/latest">
  <img src="https://img.shields.io/github/v/release/Voblit/ACT?include_prereleases" />
</a>

</div>
</p>

ACT is a smol, statically typed language that transpiles into C, then lets GCC build the binary. It looks like C with no header files, no STUPID IDIOTIC ANNOYING `malloc` NONSENSE, and my favorite bits of D and C++ smashed in.

Example hello world:
```cpp
import std;

main() {
    std::io << "Hello, world!" << std::endl;
    return 0;
}
```

> **Status:** released.

## Why ACT?


- **I like it.** Crafted specifically to suit what I like in a programming language.
- **Transpiles to C.** And C is apparently fast, so it is too.
- **I said so.** So you better use it! :)

## Install

You need a D compiler (to build `actc`) and GCC or Clang (to build your programs). This is multiplatform, as long as dub is installed.

```
dub build
```

Optional but recommended: install the Boehm GC library for automatic memory cleanup since I didn't make an automatic garbage collector.

## Usage

```
./ACT hello.act                 
./ACT --run hello.act           
./ACT --run todo.act add milk   
./ACT --only-c hello.act        
./ACT -lcurl --run app.act      
```

| Command | What it does |
|---|---|
| `actc file.act` | Transpiles, calls the compiler, then moves the binaries to the folder. |
| `--run` | Runs the program, sending anything after the filename as input |
| `--only-c` | Just transpiles |
| `--multi` | Transpiles and compiles multiple files at once |
| `--wizard` | ULTRA 1337 WIZARD MODE!!1 |
| `-lname`, `file.c` | Passed through to GCC |
| `--customName` | sets output executeable's name same as original file, without this it just becomes a.out or a.exe |
## The language at a glance

```cpp
import std;

struct Item {
    string name;
    int qty;
}

total(Item[] items) {
    int sum = 0;
    foreach (item; items) {
        sum += item.qty;
    }
    return sum;
}

main() {
    Item[] cart = [Item("Ti-89-T", 1), Item("Gum", 5)]; % this is my actual shopping list
    cart ~= Item("Books", 2);
    std::io << "items: " << total(cart) << std::endl;
}
```
## Features and such.
| Feature | Looks like |
|---|---|
| Comments | `% like this` |
| Types | `int`, `float`, `bool`, `string`, `auto` |
| Arrays | `int[] a = [1, 2];  a ~= 3;  a[0]  a.length` |
| Slices (copies) | `a[1..3]`, `a[1..$]`, `"text"[0..2]` |
| Strings | `"a" ~ "b"`, `==`, `.length` |
| Print and read | `std::io << x;`  `std::io >> x;` |
| Loops | `for`, `foreach (i; 0..10)`, `foreach (x; a)`, `while` |
| Branching | `if` / `else`, `switch` / `case` / `default` |
| Functions | `add(int a, int b) { return a + b; }`, return type autoguessed |
| Globals and constants | `int count = 0;  const int MAX = 10;` |
| Structs and unions | `struct P { int x; }  P p = P(1);  p.x` |
| Pointers | `Node* n;  &x  *p  n->next` |
| Operator overloading | `operator+(Vec2 a, Vec2 b) { ... }` then `a + b` |
| Imports | `import geometry;  geometry::area(s)` |
| Command-line args | `main(string[] args)` |
| Files | `std::readText`, `std::write`, `std::append`, `std::exists` |
| Text helpers | `std::split`, `std::find`, `std::toInt`, `std::toFloat`, `std::toString` |
| Calling C | `extern "math.h" float pow(float, float);` |

## Differences! :

- Modulo operator is `mod` because I wanted to be quirky and make `%` be a comment.
- Braces are *required* on every `if`, `while` and `for`.
- Taking a variable's address (`&x`) keeps it alive after its function returns, so there is no `malloc` or `free`.
- Structs are copied when passed or assigned. Arrays are shared.

### read docs.md for a better guide on how teh lang works.

## How it works

`ACT` runs a lexer, a parser and a code generator written in D, then calls GCC to compile. All the generated C code goes into a folder called build and the binaries are pulled out of it.

## Contributing

Issues and ideas are welcome. Please include the `.act` code and the error message when reporting a bug.

## License

MIT.
