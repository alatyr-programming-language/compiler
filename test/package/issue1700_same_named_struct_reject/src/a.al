pub I := struct { mut v : u64 }
pub S := struct { mut n : u32, mut q : [u64; 2], mut i : I }
pub add := fn(in out x : u64) { x = x + 2 }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
