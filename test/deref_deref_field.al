## Priority-1 soundness: a field access through a NESTED deref (pointer-to-pointer-to-struct),
## `deref(deref(pp)).field`, must READ + WRITE the right field — was silently 0 (read) / a no-op
## (write) because the deref-field pointee resolver had no `deref(<Deref>).f` branch (the pointee-of-
## pointee type wasn't recovered → `pushq $0` / a `-0(%rbp)` store). Depth-2 concrete; deeper nests
## and generic-erased pointees remain unresolved (fall through, not silently claimed).
## #2049: the place of such a store is an expression too, so what is used only in it is emitted: `at` and
## the string literal `named` takes were undefined references at link.
Box := struct { v : u64, w : u64 }
mut seen : u64 = 0
at := fn(p : ptr(mut Box)) -> ptr(mut Box) { seen = seen + 1 ; return p }
idp := fn(T : type, p : ptr(mut T)) -> ptr(mut T) { return p }
add := fn(a : u64, b : u64 = 10) -> u64 { a + b }
named := fn(p : ptr(mut Box), n : str) -> ptr(mut Box) { seen = seen + u64(n.len) ; return p }
main := fn() -> u64 {
  mut b := Box(v = 0, w = 0)
  mut p := ptr(mut b)
  pp := ptr(mut p)                     ## pp : ptr(mut ptr(mut Box))
  ## WRITE through the nested deref (field at offset 0 and offset != 0)
  deref(deref(pp)).v = 40
  deref(deref(pp)).w = 2
  ## bind-mid: p2 := deref(pp) must infer ptr(mut Box)
  p2 := deref(pp)
  x := deref(p2).v                     ## 40
  ## READ through the nested deref
  y := deref(deref(pp)).w              ## 2
  ## a call, a generic instance and a string argument in the place (#2049)
  deref(at(p)).v = 5
  if b.v != 5 or seen != 1 { return 1 }
  deref(idp(Box, p)).w = 6
  if b.w != 6 { return 2 }
  deref(named(p, "abc")).v = 7
  if b.v != 7 or seen != 4 { return 3 }
  ## #2193: a value loop's body and its `break` value get their omitted default too (the shared IR does not
  ## build a defaulted call, and `main` is on the legacy emitter here already)
  mut w : u64 = 0
  z : u64 = loop {
    w = add(0)
    break w
  }
  if z != 10 { return 4 }
  t : u64 = loop { break add(1) }
  if t != 11 { return 5 }
  return x + y                         ## 42
}
## expect: run 42
