## e2e — the shared IR passes a scalar place to an `out` / `in out` parameter (the caller side of #1962).
## Functions §2.1: `in out` is the caller's place, read and written in place; §2.3: it is bound by a
## place argument; §4.1: passed by reference to it. Memory §5.7: no aliasing discipline, so two
## parameters may name one place and each access sees the other's write. `main` passes every place
## below by its address, and each check answers its own code when a write is lost, made late or made
## at the wrong width:
##   1 a word local, in a loop                       5 a `bool` local
##   2 a parameter passed on (`twice` -> `bump`)      6 one place bound to two parameters
##   3 a narrow signed local, read back whole         7 a mutable module scalar (`out`)
##   4 an `out` local the callee only writes          8 an element of a word array local
## `main` and `twice` are IR-built and selected on x86_64 (`check_ir_took`); wasm keeps them legacy,
## whose callee traps at the write (#1692).
## spec: Functions §2.1, §2.3, §4.1; Memory §1.6, §5.7
## expect: run 42
bump := fn(in out n : usize) { n = n + 1 }
twice := fn(in out n : usize) {
  bump(n)
  bump(n)
}
neg := fn(in out v : i32) { v = v - 5 }
flip := fn(in out f : bool) { f = not f }
fill := fn(out r : u64) { r = 40 }
both := fn(in out a : u64, in out b : u64) {
  a = a + 1
  b = b * 10
}
mut G : u64 = 0
give := fn(out y : u64) { y = 9 }
add := fn(in out x : u64, d : u64) { x = x + d }

main := fn() -> u64 {
  mut n : usize = 0
  mut i : usize = 0
  while i < 5 {
    bump(n)
    i = i + 1
  }
  if n != 5 { return 1 }
  twice(n)
  if n != 7 { return 2 }
  mut v : i32 = 2
  neg(v)
  if v != -3 { return 3 }
  if i64(v) + 3 != 0 { return 3 }
  mut y : u64 = 1
  fill(y)
  if y != 40 { return 4 }
  mut f : bool = true
  flip(f)
  if f { return 5 }
  flip(f)
  if not f { return 5 }
  mut x : u64 = 2
  both(x, x)
  if x != 30 { return 6 }
  give(G)
  if G != 9 { return 7 }
  mut xs : [u64; 3] = [1, 2, 3]
  add(xs[1], 20)
  add(xs[i - 3], 5)
  if xs[0] != 1 or xs[1] != 22 or xs[2] != 8 { return 8 }
  u64(n) + y - 5
}
