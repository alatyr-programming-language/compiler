## The root module of the same name: farther from `geo::os` than `geo::kinds`.
pub Er := enum { Other(i32), B, A }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
