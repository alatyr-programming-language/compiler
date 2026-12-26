Leaf := struct { b : u64, a : u64 }
text := fn() -> u64 {
  t := "one
module n z
"
  t.len
}
sr := fn(x : Leaf) -> u64 { x.b }
pub own := fn() -> u64 {
  if text() != 15 { return 0 }
  sr(Leaf(a = 3, b = 19))
}
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject
