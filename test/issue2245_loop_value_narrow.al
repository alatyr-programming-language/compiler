## expect: run 42
## #2245, Control Flow §7.2: a struct of one field narrower than a word, plain and from a generic instance,
## leaves a value loop whole into a binding with and without its type, an assignment, a field and a
## struct literal.

One := struct { n : u32 }
W := struct { z : u64, o : One }
B := fn(T : type) -> type { struct { v : T } }
one := fn(x : u32) -> One { One(n = x) }
box := fn(T : type, v : T) -> B(T) { B(T)(v = v) }
use := fn(q : One) -> u64 { u64(q.n) }
main := fn() -> u64 {
  a : One = loop { break one(1) }
  mut c := loop { break one(2) }
  c = loop { break one(3) }
  g : B(u8) = loop { break box(u8, 4) }
  h := loop { break box(u8, 5) }
  if use(a) != 1 or use(c) != 3 or g.v != 4 or h.v != 5 { return 1 }
  mut w := W(z = 1, o = one(0))
  w.o = loop { break one(6) }
  v := W(z = 7, o = loop { break one(8) })
  if w.z != 1 or w.o.n != 6 or v.z != 7 or v.o.n != 8 { return 2 }
  r := loop { break one(41) }
  use(r) + use(a)
}
