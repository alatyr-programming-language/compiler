## #2238: `deref(<pointer expression>)` is a place (Memory §1.6): passed to an `in out` parameter it is the
## pointee itself, never a copy, and an aggregate field is read through it. The `in out` argument whose
## pointer is a call is in `test/ir_deref_agg_call.al`.
Ar := struct { base : u64, off : u64, cap : u64 }
Pc := struct { n : u64, ar : ptr(mut Ar) }
Nd := struct { v : u64, next : Option(ptr(mut Nd)) }
take := fn(in out a : Ar, n : u64) -> u64 { r := a.off; a.off = a.off + n; r }
## `in out` arguments: a pointer field of a struct behind a pointer, and of a parameter
tfield := fn(p : ptr(Pc)) -> u64 { take(deref(p.ar), 5) }
tinout := fn(in out c : Pc) -> u64 { take(deref(c.ar), 6) }
## an aggregate field through a pointer name and through a call
step := fn(q : ptr(mut Nd)) -> ptr(mut Nd) { q }
next1 := fn(q : ptr(mut Nd)) -> Option(ptr(mut Nd)) { deref(q).next }
next2 := fn(q : ptr(mut Nd)) -> Option(ptr(mut Nd)) { deref(step(q)).next }
sum := fn(h : ptr(mut Nd)) -> u64 {
  mut r : u64 = 0
  mut c : Option(ptr(mut Nd)) = Option(ptr(mut Nd)).Some(h)
  loop {
    match c {
      Some(q) => { r = r + deref(step(q)).v; c = deref(step(q)).next }
      None => { break }
    }
  }
  r
}
val := fn(o : Option(ptr(mut Nd))) -> u64 { match o { Some(q) => { deref(step(q)).v }; None => { 0 } } }
main := fn() -> u64 {
  mut a := Ar(base = 1, off = 10, cap = 100)
  mut pc := Pc(n = 3, ar = ptr(mut a))
  if tfield(ptr(pc)) != 10 { return 1 }
  if tinout(pc) != 15 { return 2 }
  if a.off != 21 or a.base != 1 or a.cap != 100 { return 4 }
  mut n3 := Nd(v = 30, next = Option(ptr(mut Nd)).None)
  mut n2 := Nd(v = 20, next = Option(ptr(mut Nd)).Some(ptr(mut n3)))
  mut n1 := Nd(v = 10, next = Option(ptr(mut Nd)).Some(ptr(mut n2)))
  if sum(ptr(mut n1)) != 60 { return 6 }
  if val(next1(ptr(mut n1))) != 20 { return 7 }
  if val(next2(ptr(mut n3))) != 0 { return 8 }
  42
}
## expect: run 42
