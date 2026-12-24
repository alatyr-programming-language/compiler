pub P := struct { a : u64 }
pub twice := fn(x : u64) -> u64 { x * 2 }
half := fn(x : u64) -> u64 { x }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
