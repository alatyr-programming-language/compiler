## #1992: a struct whose fields are typed by a brand or a type alias over a kernel scalar is laid out by
## the shared IR like one with the scalar itself: a brand never changes representation (Types §5.4), and
## the name `Wd` stands for `usize`, so each field here is one word. `mk` (struct result), `sum` (by-value
## parameter, field reads), `bump` (field writes through a pointer) and `main` are IR-built on x86_64;
## `lround` holds a float local, which keeps it on the legacy emitter, so the struct crosses between
## IR-built and legacy code in both directions, by value and as a result. The twins trap on the brand
## conversion `Id(i)` (#1197), as on every brand-constructing fixture.
Id := brand(u64)
Off := brand(i64)
Wd := usize
R := struct { id : Id, off : Off, w : Wd, n : u64 }
mk := fn(i : u64) -> R { R(id = Id(i), off = Off(0 - 3), w = 5, n = 7) }
sum := fn(r : R) -> i64 { i64(u64(r.id)) + i64(r.off) + i64(r.w) + i64(r.n) }
bump := fn(p : ptr(mut R)) {
  p.id = Id(u64(p.id) + 1)
  p.n = p.n + 1
}
## legacy: reads every field and answers a new struct
lround := fn(r : R) -> R {
  z : f64 = 1.0
  R(id = Id(u64(r.id) * 2), off = Off(i64(r.off) - 1), w = r.w + 1, n = r.n)
}
main := fn() -> u64 {
  mut r := mk(30)
  ## 30 - 3 + 5 + 7 = 39
  if sum(r) != 39 { return 1 }
  bump(ptr(mut r))
  if sum(r) != 41 or u64(r.id) != 31 or r.n != 8 { return 2 }
  q := lround(mk(10))
  ## 20 - 4 + 6 + 7 = 29
  if sum(q) != 29 or i64(q.off) != 0 - 4 { return 3 }
  u64(sum(r) + 1)
}
## expect: run 42
## The `ir_cross` row in scripts/e2e.sh keeps the legacy side legacy once the shared IR builds a float local.
