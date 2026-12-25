## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
g := fn() -> u64 { 40 }
pub h := fn() -> u64 { g() }
