pub S := struct { mut n : u64, mut m : u64 }
pub add := fn(in out x : u64, by : u64) { x = x + by }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
