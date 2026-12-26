pub Id := brand(u64)
pub Low := brand(i64)
pub Small := brand(u8)
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
