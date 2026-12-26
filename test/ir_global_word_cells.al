## #1960: two kinds of one-word module binding the shared IR reads and writes on x86_64. A `mut` global
## of a brand, initialized by the constructor over a literal, starts at that literal (Types §4.4: a brand
## has its underlying type's representation); it read back as zero before, and so did a branded array
## (#674). A `mut` global of a niche-folded `Option(ptr(T))` is stored whole: a literal, a parameter,
## another such global and a field. `gv` and `hv` hold a float local, which keeps them on the legacy
## emitter, so each store is read back on both paths.
Id := brand(usize)
Node := struct { v : u64, next : Option(ptr(mut Node)) }
mut G : Id = Id(5)
K : Id = Id(6)
mut ARR : [Id; 3] = [Id(1), Id(2), Id(3)]
FIX : [2]Id = [Id(4), Id(9)]
mut HEAD : Option(ptr(mut Node)) = Option.None
mut SAVE : Option(ptr(mut Node)) = Option.None

gv := fn() -> usize {
  z : f64 = 1.0
  usize(G)
}
hv := fn() -> u64 {
  z : f64 = 1.0
  match HEAD { Some(p) => { deref(p).v }; None => { 0 } }
}
gget := fn() -> usize { usize(G) + usize(K) }
gput := fn(x : Id) { G = x }
bump := fn(in out x : Id) { x = Id(usize(x) + 1) }
gbump := fn() { bump(G) }
set := fn(p : ptr(mut Node)) { HEAD = Option(ptr(mut Node)).Some(p) }
clear := fn() { HEAD = Option.None }
fromp := fn(o : Option(ptr(mut Node))) { HEAD = o }
keep := fn() { SAVE = HEAD }
back := fn() { HEAD = SAVE }
step := fn(n : Node) { HEAD = n.next }

main := fn() -> u64 {
  if gv() != 5 { return 1 }
  if gget() != 11 { return 2 }
  gput(Id(30))
  if gv() != 30 { return 3 }
  gbump()
  if gv() != 31 or gget() != 37 { return 4 }
  if usize(ARR[0]) + usize(ARR[1]) * 10 + usize(ARR[2]) * 100 != 321 { return 5 }
  if usize(FIX[0]) + usize(FIX[1]) * 10 != 94 { return 12 }
  mut a := Node(v = 20, next = Option.None)
  mut b := Node(v = 9, next = Option(ptr(mut Node)).Some(ptr(mut a)))
  if hv() != 0 { return 6 }
  set(ptr(mut a))
  if hv() != 20 { return 7 }
  keep()
  clear()
  if hv() != 0 { return 8 }
  step(b)
  if hv() != 20 { return 9 }
  fromp(Option(ptr(mut Node)).Some(ptr(mut b)))
  if hv() != 9 { return 10 }
  back()
  if hv() != 20 { return 11 }
  42
}
## expect: run 42
## The `ir_cross` row in scripts/e2e.sh keeps the legacy side legacy once the shared IR builds a float local.
