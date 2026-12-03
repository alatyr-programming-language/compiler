## e2e — #1962 (IR coverage): a scalar `out` / `in out` parameter is built by the shared IR as a
## reference to the caller's place. Functions §2.1: `in out` is the caller's place, read and written in
## place; §4.1: passed by reference to it; Memory §5.7: no aliasing discipline, so two parameters, or a
## parameter and a module global, may name one place and each access sees the other's writes. Each
## check below answers a different code when a write is lost, made late (copy-in / copy-out) or made
## at the wrong width:
##   1 a write the caller reads back, in a loop        5 a narrow signed value read whole by the caller
##   2 read-modify-write with an `in` argument          6 a `bool` written back
##   3 two parameters bound to the same place           7 an `out` written, then read in the callee
##   4 a write seen through a module global mid-call    8 an `out` that only writes
## The callees are IR-built on x86_64, aarch64 and riscv64 and called by the legacy-emitted `main` (the
## IR does not pass a scalar place yet); wasm keeps them legacy, whose callee traps at the write (#1692).
## expect: run 42
inc := fn(in out n : usize) { n = n + 1 }
acc := fn(in out s : u64, x : u64) { s = s * 2 + x }
both := fn(in out a : u64, in out b : u64) {
  a = a + 1
  b = b * 10
}
mut G : u64 = 0
peek := fn() -> u64 { G }
setg := fn(in out n : u64) -> u64 {
  n = 7
  peek()
}
neg := fn(in out v : i32) { v = v - 5 }
flip := fn(in out f : bool) { f = not f }
rw := fn(out r : u64, out q : u64) {
  r = 20
  q = r + 1
}
fill := fn(out r : u64) { r = 40 }

main := fn() -> u64 {
  mut n : usize = 0
  mut i : usize = 0
  while i < 5 {
    inc(n)
    i = i + 1
  }
  if n != 5 { return 1 }
  mut s : u64 = 1
  acc(s, 3)
  acc(s, 4)
  if s != 14 { return 2 }
  mut x : u64 = 2
  both(x, x)
  if x != 30 { return 3 }
  if setg(G) != 7 { return 4 }
  if G != 7 { return 4 }
  mut v : i32 = 2
  neg(v)
  if v != -3 { return 5 }
  if i64(v) + 3 != 0 { return 5 }
  mut f : bool = true
  flip(f)
  if f { return 6 }
  flip(f)
  if not f { return 6 }
  mut r : u64 = 0
  mut q : u64 = 0
  rw(r, q)
  if r != 20 or q != 21 { return 7 }
  mut y : u64 = 1
  fill(y)
  if y != 40 { return 8 }
  42
}
