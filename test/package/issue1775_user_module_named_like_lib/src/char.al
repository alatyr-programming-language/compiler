## A user module named like the library's `base::char`, with its own `to_upper`.
pub to_upper := fn(c : u8) -> u8 { c - 55 }
pub run := fn() -> u64 { u64(to_upper(97)) }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
