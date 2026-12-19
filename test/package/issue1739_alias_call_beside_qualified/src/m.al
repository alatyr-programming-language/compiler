## Module `m`: two functions the root calls, one by its path and one through an alias.
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
pub mk := fn() -> u64 { 21 }
pub two := fn() -> u64 { 2 }
## expect: reject
