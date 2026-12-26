## #1992: a function whose signature holds a view of narrow elements is emitted once, from the shared IR,
## when every function that may call it is IR-built too. The two emitters step such a view differently, so
## with a legacy caller the legacy body stays beside the IR-built one (#1622).
##   * `sum8`, `pick`: called by IR-built functions only;
##   * `outer` calls `inner`: a caller with a narrow view in its own signature counts when it is emitted
##     once itself;
##   * `both`: `leg` converts a float to `f32` and back on purpose, which the shared IR does not build, so
##     it is legacy and `both` keeps its legacy body, and so does `under`, which that body calls.
## A name in a comment, as here, is no caller: `sum8(xs)`.
sum8 := fn(xs : Slice(u8)) -> u64 {
  mut t : u64 = 0
  for i in 0..xs.len { t = t + u64(xs[i]) }
  t
}
pick := fn(xs : Slice(u8), i : usize) -> u64 { u64(xs[i]) }
inner := fn(xs : Slice(u8)) -> u64 { u64(xs[1]) }
outer := fn(xs : Slice(u8)) -> u64 { inner(xs) * 2 }
under := fn(xs : Slice(u8)) -> u64 { u64(xs[2]) }
both := fn(xs : Slice(u8)) -> u64 { under(xs) + 1 }
leg := fn() -> u64 {
  f : f64 = 0.5
  g : f64 = f64(f32(f))
  b : [u8; 3] = [7, 8, 9]
  if g > 1.0 { 0 } else { both(b[0..3]) }
}
viab := fn() -> u64 {
  b : [u8; 3] = [7, 8, 20]
  both(b[0..3])
}
main := fn() -> u64 {
  b : [u8; 4] = [200, 100, 50, 25]
  if sum8(b[0..4]) != 375 { return 1 }
  if sum8(b[1..3]) != 150 { return 2 }
  if pick(b[0..4], 3) != 25 { return 3 }
  if outer(b[0..4]) != 200 { return 4 }
  if viab() != 21 { return 5 }
  if leg() != 10 { return 6 }
  42
}
## expect: run 42
