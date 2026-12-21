## #2183 (epic #1992): `x := e?` whose success payload is a struct or an enum, built from the shared IR.
## On success the value of `e?` is the payload, copied out of the operand; on failure the function
## returns the failure in its own result type (`None`, or `Err` with the operand's error, a scalar or a
## struct). Each check returns its own code on failure; 42 when all hold. The twins and wasm still emit
## these functions with their legacy emitters, where `?` is a fail-loud stub (#1202).
Pt := struct { x : u64, y : u64 }
Big := struct { a : u64, b : u64, c : u64 }
Fault := struct { code : u64, at : u64 }
Shape := enum { Sq(u64), Rect(u64, u64) }

pick := fn(n : u64) -> Option(Pt) {
  if n == 0 { return Option(Pt).None }
  Option(Pt).Some(Pt(x = n, y = n + 1))
}
sum_pt := fn(n : u64) -> Option(u64) {
  p := pick(n)?
  q := pick(p.y)?
  Option(u64).Some(p.x + p.y + q.x + q.y)
}
load := fn(n : u64) -> Result(Big, u64) {
  if n > 50 { return Result(Big, u64).Err(n) }
  Result(Big, u64).Ok(Big(a = n, b = 2 * n, c = 3 * n))
}
total := fn(n : u64) -> Result(u64, u64) {
  g := load(n)?
  h := load(g.c)?
  Result(u64, u64).Ok(g.a + g.b + g.c + h.a)
}
probe := fn(n : u64) -> Result(Pt, Fault) {
  if n > 9 { return Result(Pt, Fault).Err(Fault(code = 7, at = n)) }
  Result(Pt, Fault).Ok(Pt(x = n, y = 10 - n))
}
relay := fn(n : u64) -> Result(Pt, Fault) {
  p := probe(n)?
  r := probe(p.x + 5)?
  Result(Pt, Fault).Ok(Pt(x = p.x + r.x, y = p.y + r.y))
}
shape := fn(n : u64) -> Option(Shape) {
  if n == 0 { return Option(Shape).None }
  if n == 1 { return Option(Shape).Some(Shape.Sq(4)) }
  Option(Shape).Some(Shape.Rect(n, n + 2))
}
area := fn(n : u64) -> Option(u64) {
  s := shape(n)?
  v : u64 = match s { Sq(k) => k * k; Rect(w, h) => w * h }
  Option(u64).Some(v)
}
main := fn() -> u64 {
  a : u64 = match sum_pt(3) { Some(v) => v; None => 100 }
  if a != 16 { return 1 }
  b : u64 = match sum_pt(0) { Some(v) => v; None => 5 }
  if b != 5 { return 2 }
  c : u64 = match total(2) { Ok(v) => v; Err(e) => e + 1000 }
  if c != 18 { return 3 }
  d : u64 = match total(20) { Ok(v) => v; Err(e) => e }
  if d != 60 { return 4 }
  f : u64 = match relay(1) { Ok(p) => p.x * 100 + p.y; Err(x) => x.code }
  if f != 713 { return 5 }
  g : u64 = match relay(12) { Ok(p) => p.x; Err(x) => x.code * 10 + x.at }
  if g != 82 { return 6 }
  h : u64 = match relay(5) { Ok(p) => p.x; Err(x) => x.code * 100 + x.at }
  if h != 710 { return 7 }
  i : u64 = match area(1) { Some(v) => v; None => 0 }
  if i != 16 { return 8 }
  j : u64 = match area(3) { Some(v) => v; None => 0 }
  if j != 15 { return 9 }
  k : u64 = match area(0) { Some(v) => v; None => 11 }
  if k != 11 { return 10 }
  a + b + c + 3
}
## expect: run 42
