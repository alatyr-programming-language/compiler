## expect: run 42
## #2245, Control Flow §7.2: the `break` value of a value loop is a struct from a generic instance, and a
## struct of two `u32` fields. The parent failed each at the linker.

P := struct { a : u64, b : u64 }
W := struct { a : u32, b : u32 }
mk := fn(x : u64) -> P { P(a = x, b = 2) }
mw := fn(x : u32) -> W { W(a = x, b = 1) }
same := fn(T : type, v : T) -> T { v }
main := fn() -> u64 {
  p : P = loop { break same(P, mk(29)) }
  w : W = loop { break mw(10) }
  p.a + p.b + u64(w.a) + u64(w.b)
}
