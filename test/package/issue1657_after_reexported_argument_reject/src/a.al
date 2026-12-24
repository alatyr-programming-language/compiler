pub T := struct { x : u64 }
pub Box := fn(U : type) -> type { struct { v : u64, w : u64 } }
pub mk := fn() -> Box(T) { return Box(T)(v = 40, w = 2) }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
