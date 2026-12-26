pub Id := n::Id
kr := fn(p : Id) -> u64 { u64(p) }
pub own := fn() -> u64 { kr(Id(4)) }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
