## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
pub a := fn() -> u64 { 20 }
pub b := fn() -> u64 { 2 }
pub c := fn() -> u64 { 15 }
pub d := fn() -> u64 { 5 }
