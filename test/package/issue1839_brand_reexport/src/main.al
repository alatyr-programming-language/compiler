Id := n::Id
Low := n::Low
Small := n::Small
Rec := struct { tag : Small, id : Id }
rd := fn(p : Id) -> u64 { u64(p) }
mk := fn(v : u64) -> Id { Id(v) }
less := fn(a : Low, b : Low) -> bool { a < b }
through := fn(p : ptr(Id)) -> u64 { u64(deref(p)) }
main := fn() -> u64 {
  if rd(n::Id(11)) != 11 { return 1 }
  if rd(mk(12)) != 12 { return 2 }
  x : Id = n::Id(13)
  if u64(x) != 13 { return 3 }
  y := Id(14)
  if through(ptr(y)) != 14 { return 4 }
  if not less(Low(0 - 1), Low(1)) { return 5 }
  r := Rec(id = Id(15), tag = Small(3))
  if u64(r.id) != 15 or u64(u8(r.tag)) != 3 { return 6 }
  38 + k::own()
}
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
