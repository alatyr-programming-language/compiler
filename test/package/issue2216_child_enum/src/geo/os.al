## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
pub mk := fn(p : geo::os::kinds::P) -> kinds::Er {
  if p.a == 0 { return kinds::Er.A }
  kinds::Er.B(p)
}
