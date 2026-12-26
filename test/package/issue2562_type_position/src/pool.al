Pool := struct { used : u64 }
pub take := fn(in out self : Pool, T : type, n : u64) -> u64 {
  self.used = self.used + n
  self.used
}
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
