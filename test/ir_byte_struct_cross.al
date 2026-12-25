## #1814 / #2000: a BYTE-tier struct whose scalar fields share words (`L`: `tag` and `prov` in one word,
## Types §6.1) crosses a call as its §6.1 image. As a result it is returned as the image's words (`mk`,
## `id`, `mp`); as an argument it is passed as the address of a caller-owned image (`pass`, `fwd`).
## `mk`, `id`, `sum`, `pass`, `fwd`, `mp` and `main` are IR-built on x86_64. `lmk`, `lsum` and `lget` hold
## a float local, which keeps them on the legacy emitter, so every direction is crossed: an IR result read
## by a legacy caller (`lget`), a legacy result read by an IR caller (`main`), an IR argument to a legacy
## callee (`fwd`) and to an IR one (`pass`). Each field holds a distinct value, so a field read one byte or
## one word off answers a wrong sum. The twins keep every function on either side of these crossings
## legacy, and their legacy emitters stub a standard-byte by-value boundary (#1191), so they trap.
L := struct { ns : usize, nl : usize, tag : u8, prov : u8, tns : usize, tnl : usize }
P := struct { a : u32, b : i32 }
mk := fn(n : usize) -> L { L(ns = n, nl = 2, tag = 3, prov = 4, tns = 5, tnl = 6) }
id := fn(l : L) -> L { l }
sum := fn(l : L) -> usize { l.ns + l.nl + usize(l.tag) * 10 + usize(l.prov) * 100 + l.tns + l.tnl }
pass := fn(n : usize) -> usize { sum(L(ns = n, nl = 1, tag = 7, prov = 9, tns = 2, tnl = 3)) }
fwd := fn(n : usize) -> usize { lsum(L(ns = n, nl = 1, tag = 1, prov = 2, tns = 3, tnl = 4)) }
mp := fn(x : u32) -> P { P(a = x, b = 0 - 5) }
## legacy
lmk := fn(n : usize) -> L {
  z : f64 = 1.0
  L(ns = n, nl = 8, tag = 5, prov = 6, tns = 7, tnl = 9)
}
lsum := fn(l : L) -> usize {
  z : f64 = 1.0
  sum(l)
}
lget := fn() -> usize {
  z : f64 = 1.0
  l := id(mk(1))
  q := mp(3)
  if q.b != 0 - 5 { return 0 }
  l.ns + usize(l.tag) + usize(l.prov) * 10 + l.tnl + usize(q.a)
}
main := fn() -> u64 {
  ## 1 + 3 + 40 + 6 + 3 = 53
  if lget() != 53 { return 1 }
  ## 10 + 1 + 70 + 900 + 2 + 3 = 986
  if pass(10) != 986 { return 2 }
  ## 20 + 1 + 10 + 200 + 3 + 4 = 238
  if fwd(20) != 238 { return 3 }
  l := lmk(4)
  ## 4 + 8 + 50 + 600 + 7 + 9 = 678
  if sum(l) != 678 or l.prov != 6 { return 4 }
  q := mp(7)
  if q.a != 7 or q.b != 0 - 5 { return 5 }
  42
}
## expect: run 42
## The `ir_cross` row in scripts/e2e.sh keeps the legacy side legacy once the shared IR builds a float local.
