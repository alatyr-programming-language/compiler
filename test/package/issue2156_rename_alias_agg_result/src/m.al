## Module `m`: a two-word and a three-word struct result, and a function that takes one by value.
pub S := struct { a : u64, b : u64 }
pub W := struct { x : u64, y : u64, z : u64 }
pub mk := fn() -> S { return S(a = 10, b = 1) }
pub wide := fn(n : u64) -> W { return W(x = n, y = n + 1, z = n + 2) }
pub weigh := fn(s : S) -> u64 { return s.a * 2 + s.b }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
