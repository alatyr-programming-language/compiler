## expect: run 42
## #2245, Control Flow §7.2: a struct of one word leaves a value loop whole wherever the loop stands: a
## binding with and without its type, an assignment, a call argument, a returned value,
## a field, a struct literal and an enum payload. A copy, a pointer and a call then read it.

One := struct { n : u64 }
W := struct { z : u64, o : One }
one := fn(x : u64) -> One { One(n = x) }
use := fn(q : One) -> u64 { q.n }
far := fn(q : ptr(One)) -> u64 { deref(q).n }
ret := fn(x : u64) -> One { return loop { break one(x) } }
main := fn() -> u64 {
  a : One = loop { break one(1) }
  b := loop { break one(2) }
  mut c : One = one(90)
  c = loop { break one(3) }
  d := c
  e := ret(4)
  if use(a) != 1 or far(ptr(b)) != 2 or d.n != 3 or e.n != 4 { return 1 }
  mut w := W(z = 1, o = One(n = 0))
  w.o = loop { break one(6) }
  if w.z != 1 or w.o.n != 6 { return 2 }
  v := W(z = 7, o = loop { break one(8) })
  if v.z != 7 or v.o.n != 8 { return 3 }
  use(loop { break one(41) }) + a.n
}
