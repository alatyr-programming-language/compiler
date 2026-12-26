pub Leaf := struct { a : u64, b : u64 }
pub Ev := enum { A(u64), B(u64) }
pub zero := fn() -> u64 { 0 }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
