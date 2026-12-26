## #1992 — `s[i] = v` through a view of scalars, built in the shared IR (Types §6.4, §7). The base and the
## index are read before the value, so a value that moves the index (`via_call`, `via_if`) stores at the old
## one; the legacy x86_64, aarch64 and riscv64 emitters read the index again after the value.
bump := fn(in out i : usize) -> u64 { i = 0  5 }
via_call := fn() -> u64 {
  mut a : [u64; 4] = [1, 2, 3, 4]
  s := a[0..4]
  mut i : usize = 2
  s[i] = bump(i)
  if a[2] != 5 or a[0] != 1 or i != 0 { return 1 }
  0
}
via_if := fn() -> u64 {
  mut a : [u64; 4] = [1, 2, 3, 4]
  s := a[0..4]
  mut i : usize = 3
  s[i] = if i == 3 { i = 1  8 } else { 9 }
  if a[3] != 8 or a[1] != 2 { return 2 }
  0
}
fill := fn(s : Slice(u64), n : usize) { for i in 0..n { s[i] = u64(i) * 3 } }
through_param := fn() -> u64 {
  mut a : [u64; 4] = [1, 2, 3, 4]
  s := a[1..4]
  fill(s, 3)
  s[2] += 1
  if a[0] != 1 or a[1] != 0 or a[2] != 3 or a[3] != 7 { return 3 }
  0
}
## A narrow element's neighbours keep their values.
narrow := fn() -> u64 {
  mut b : [u8; 5] = [1, 2, 3, 4, 5]
  t := b[1..4]
  t[1] = 200
  if b[0] != 1 or b[1] != 2 or b[2] != 200 or b[3] != 4 or b[4] != 5 { return 4 }
  mut d : [i32; 3] = [1, 2, 3]
  w := d[0..3]
  w[1] = -7
  if d[0] != 1 or d[1] != -7 or d[2] != 3 { return 5 }
  0
}
main := fn() -> u64 {
  r1 := via_call()
  if r1 != 0 { return r1 }
  r2 := via_if()
  if r2 != 0 { return r2 }
  r3 := through_param()
  if r3 != 0 { return r3 }
  r4 := narrow()
  if r4 != 0 { return r4 }
  42
}
## expect: run 42
