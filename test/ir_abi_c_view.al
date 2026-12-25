## #1992: an IR-built caller passes an `@abi(c)` function a view of narrow elements at the elements' own size
## (Types §6.4) and an `in out` scalar as its place (Functions §4.1). `emit_fn` lays a narrow array out one
## word per element, so its caller made `total` read 10 of `[10, 11, 20, 1]`, and it crashed on `add`.
## spec: Functions §4.1, §6.1; Types §6.4
@export("icv_total") total := @abi(c) fn(xs : Slice(u16)) -> u64 {
  mut t : u64 = 0
  for x in xs { t = t + u64(x) }
  t
}
@export("icv_last") last := @abi(c) fn(xs : Slice(i32)) -> i64 { i64(xs[xs.len - 1]) }
@export("icv_octets") octets := @abi(c) fn(xs : Slice(u8)) -> u64 { u64(xs[1]) * 2 + u64(xs[2]) }
@export("icv_add") add := @abi(c) fn(in out x : i64, k : i64) { x = x + k }

views := fn() -> u64 {
  a : [u16; 4] = [10, 11, 20, 1]
  if total(a[0..4]) != 42 { return 1 }
  if total(a[1..3]) != 31 { return 2 }
  b : [i32; 3] = [7, 8, -9]
  if last(b[0..3]) != -9 { return 3 }
  c : [u8; 3] = [1, 2, 3]
  if octets(c[0..3]) != 7 { return 4 }
  0
}
place := fn() -> u64 {
  mut q : i64 = 40
  add(q, 2)
  if q != 42 { return 5 }
  0
}

main := fn() -> u64 {
  mut r := views()
  if r == 0 { r = place() }
  if r == 0 { 42 } else { r }
}
## expect: run 42
