# ACT Lang Reference

## Basic thingies

| Feature | Syntax |
|---|---|
| Comments | `% with this thingy` |
| Types | `int`, `float`, `bool`, `string`, `auto` |
| Arrays | `int[] a = [1, 2];  a ~= 3;  a[0]  a.length` |
| Strings | `"a" ~ "b"` (this is concatenation) |
| I/O | `std::io << x;  std::io >> x;` |
| Constants | `std::endl`, `std::space`, `std::tab`, `std::comma`, `std::quote` |
| Loops | `foreach (i; 0..10)`, `foreach (x; a)`, `while (c)` |
| Functions | `add(int a, int b) { return a + b; }` |
| Remainder | `a mod b` |
| Slices | `a[1..3]`, `a[1..$]`, `s[0..2]` |
| Structs | `struct P { int x; }  P p = P(1);  p.x` |
| Imports | `import rand;  rand::RandInt(2,5)` |
| Pointers | `Node node; node.val = val;node.next = *head; *head = &node;` |
| Unions | `union V { int i; float f; }  V v;  v.i = 1;` |

Arrays are shared, so handing one to a function does not create a copy. Contrary to this, structs are copied when handed or assigned. Declare structs before using them (duh).
There is no `new` keyword, or `malloc.` For creating linked lists, use the examples in pointers, while for arrays, just do `~=`.

## Controlling teh program and variables

| Feature | Syntax |
|---|---|
| C-style loops | `for (int i = 0; i < 10; i++) { }` |
| Switch | `switch (x) { case 1: ... break; default: ... }` |
| Globals and constants | `int count = 0;  const int MAX = 10;` |
| Command-line arguments | `main(string[] args)` |
| Ternary operator | `x > 5 ? "big" : "small"` |
| Enums | `enum Color { Red, Green = 5 }  Color c = Color.Red;` |

Switch statements work with whole numbers and require `break` to avoid falling through and exploding.

## Types and Oppeerrattoorrss

| Feature | Syntax |
|---|---|
| Other types | `char`, `byte`, `long`, `uint`, `ulong` |
| Hex literals | `0xFF` |
| Conversions | `int(x)`, `float(x)`, `char(x)` |
| Bitwise operators | `&`, `\|`, `^`, `shl`, `shr` |
| Compound bitwise assignment | `&=`, `\|=`, `^=` |
| Fixed-size arrays | `int[5] a;  int[n] b;  float[3] c = [1, 2, 3];` |
| Array slices | `a[1..3]`, `a[1..$]` |
| Nested arrays | `int[][] grid;  Node*[] list;` |

Fixed-size arrays are fixed size.

## Functions and methods

Functions, per imatree's request on Cemetech, can be overloaded and have generics. They can also be stored in variables:

```objective-c++
int function(int) f = square;
f(3);
```

For example, these two functions can live together and not explode:

```objective-c++
area(int w, int h) { ... }
area(float r) { ... }
```

Default arguments also work:

```objective-c++
greet(string name, string hi = "Hello") {
    ...
}
```

Structs can have methods inside of them:

```objective-c++
struct Vec2 {
    float x;
    float y;

    length_sq() {
        return x * x + y * y;
    }
}

Vec2 v = Vec2(3, 4);
v.length_sq();
```

## Generics

Generic functions are instantiated at compile time for each type they're used with, similar to C++ templates.

```objective-c++
largest<T>(T[] items) {
    // ...
}

largest([3, 9, 4]);
largest<string>(names);
```

Generic structs are supported as well:

```objective-c++
struct Stack<T> {
    T[] items;

    push(T v) {
        items ~= v;
    }
}

Stack<int> s;
s.push(3);
```

Unlike generic functions, generic structs need their types defined (`Pair<int, string>(1, "a")`).

## Operator overloading

Operators can be defined for structs and unions:

```objective-c++
operator+(Vec2 a, Vec2 b) {
    return Vec2(a.x + b.x, a.y + b.y);
}

Vec2 c = a + b;
```

Supported operators:

`+ - * / mod == != < > <= >= ~`

Operators don't need a module prefix, but the file defining them must be imported.

## Standard library included in `import std`

| Category | Functions |
|---|---|
| Files | `std::readText(p)`, `std::write(p, s)`, `std::append(p, s)`, `std::exists(p)` |
| Strings | `std::split(s, ",")`, `std::find(s, part)` |
| Conversions | `std::toInt(s)`, `std::toFloat(s)`, `std::toString(n)` |
| String manipulation | `std::upper`, `std::lower`, `std::trim`, `std::replace` |
| String checks | `std::startsWith`, `std::endsWith`, `std::contains` |
| Maths | `std::sqrt(x)` |
| System | `std::system("ls")` |
| Formatted output | `std::printf("%d items, %s\n", count, name)` |
| Formatted input | `std::scanf("%d %s", n, word)` |
| Character input | `std::getchar()`, `std::EOF` |

## Imports and C interoperability

You can import files by doing `import rand;`. Its globals and functions can be used by doing `rand::[name]`. ABSOLUTELY EVERYTHING imports via that, including structs, generic functions, EVERYTHING.

External C functions can be declared to be used like this:

```objective-c++
extern "math.h" float pow(float, float);

pow(2, 10);
```

## Errors and memory

```objective-c++
try {
    throw "oops";
} catch (e) {
    // ...
}

assert(x > 0, "message");
scope(exit) cleanup();
```

Division by zero, invalid array indices, and null pointer dereferences are caught as errors and the transpiler screams at you.

`scope(exit)` runs on `return`, `break`, and `continue`, but not when an error is thrown past it or when it fumbles the ball.

Memory can also be freed manually if you're feeling like it today:

```objective-c++
free(list);
free(node_ptr);
```

Freeing an array empties it; freeing a pointer releases it and sets it to `null`. You don't need to do that if Boehm GC is installed.

### anything not stated above probably wont work.
