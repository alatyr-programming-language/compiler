pub I := struct { mut v : u32 }
pub S := struct { mut n : u64, mut q : [u32; 2], mut i : I }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
