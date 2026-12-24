## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
pub P := struct { a : u64, b : u64, c : u64 }
pub Er := enum { A, B(P) }
