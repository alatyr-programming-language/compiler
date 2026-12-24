## e2e — IR-38 (#1786 cause 4): `match deref(q)` over an ENUM pointee whose type the operand's
## declaration does not spell; the builder takes it from what sema recorded for the `deref` node
## (docs/ir.md §3.8 item 8):
##   * `r := pick(e)` — an inferred local;
##   * `Some(q)` of an `Option(ptr(E))` — a payload binding of a generic enum instance;
##   * `h.e` — a struct field.
##
## #481: a nested enum place through a by-reference struct parameter, `o.inner.t`, with its payload words.
## The parameter's slot holds a pointer to the caller's block. Legacy x86 refuses it, located.
## One variant per check; each check answers its own code when it fails, 42 when all held.
E := enum { A, B(u64), C(u64, u64) }
H := struct { e : ptr(E), k : u64 }
Inner := struct { k : u64, t : E }
Outer := struct { z : u64, inner : Inner }

pick := fn(q : ptr(E)) -> ptr(E) { q }

by_local := fn(e : ptr(E)) -> u64 {
  r := pick(e)
  match deref(r) { E.A => { return 1 }; E.B(x) => { return x }; E.C(x, y) => { return x * 10 + y } }
}
by_payload := fn(o : Option(ptr(E))) -> u64 {
  match o {
    Some(q) => { match deref(q) { E.A => { return 1 }; E.B(x) => { return x }; E.C(x, y) => { return x * 10 + y } } }
    None => { return 7 }
  }
}
by_field := fn(h : H) -> u64 {
  match deref(h.e) { E.A => { return h.k }; E.B(x) => { return x }; E.C(x, y) => { return x * 10 + y } }
}
by_param := fn(o : Outer) -> u64 {
  match o.inner.t { E.A => { return 1 }; E.B(x) => { return x }; E.C(x, y) => { return x * 10 + y } }
}

main := fn() -> u64 {
  mut e := E.A
  if by_local(ptr(e)) != 1 { return 1 }
  if by_field(H(e = ptr(e), k = 5)) != 5 { return 2 }
  e = E.B(9)
  if by_local(ptr(e)) != 9 { return 3 }
  if by_payload(Option(ptr(E)).Some(ptr(e))) != 9 { return 4 }
  e = E.C(3, 4)
  if by_payload(Option(ptr(E)).Some(ptr(e))) != 34 { return 5 }
  if by_field(H(e = ptr(e), k = 5)) != 34 { return 6 }
  if by_payload(Option(ptr(E)).None) != 7 { return 7 }
  if by_param(Outer(z = 6, inner = Inner(k = 5, t = E.A))) != 1 { return 8 }
  if by_param(Outer(z = 6, inner = Inner(k = 5, t = E.B(9)))) != 9 { return 9 }
  if by_param(Outer(z = 6, inner = Inner(k = 5, t = E.C(3, 4)))) != 34 { return 10 }
  42
}
## expect: run 42
