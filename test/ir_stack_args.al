## #2125 slice 2: a call with more than six arguments is selected from the shared IR on x86_64, pushing
## the seventh and later on the stack (FN-10, ABI appendix §2 and §4.1: SysV, the seventh at the lowest
## address, a pad word first when their count is odd, the caller popping them after the call). `c1`,
## `c2` and `main` are IR-built callers; `q7`, `q8` and `pair7` IR-built callees; `l9` and `lc` hold a
## float local, which keeps them on the legacy emitter. So each direction is a call: IR to IR, IR to
## legacy, legacy to IR. Odd and even stack counts, narrow and negative stack arguments, a call whose
## arguments are themselves results of such calls, and a two-word struct result are each covered once.
Pr := struct { lo : u64, hi : u64 }
## Each position has its own weight, so a swapped or shifted slot changes the sum.
q7 := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64) -> u64 {
  a + 2 * b + 3 * c + 4 * d + 5 * e + 6 * f + 7 * g
}
## two stack arguments, narrow: `g` a byte, `h` a negative 32-bit value
q8 := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u8, h : i32) -> u64 {
  mut s : u64 = a + b + c + d + e + f + u64(g)
  if h < 0 { s = s + u64(0 - h) }
  s
}
## a struct result received in registers after the stack words are popped
pair7 := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64) -> Pr {
  Pr(lo = a + b + c, hi = d + e + f + 10 * g)
}
## legacy callee, three stack arguments
l9 := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64, i : u64) -> u64 {
  z : f64 = 1.0
  a + b + c + d + e + f + 10 * g + 100 * h + 1000 * i
}
c1 := fn() -> u64 {
  ## 1 + 2 + 3 + 4 + 5 + 6 + 7 * 7 = 70
  r7 := q7(1, 1, 1, 1, 1, 1, 7)
  if r7 != 70 { return 1 }
  ## 6 + 200 + 5 = 211
  r8 := q8(1, 1, 1, 1, 1, 1, 200, 0 - 5)
  if r8 != 211 { return 2 }
  ## 6 + 30 + 400 + 5000 = 5436
  r9 := l9(1, 1, 1, 1, 1, 1, 3, 4, 5)
  if r9 != 5436 { return 3 }
  p := pair7(1, 2, 3, 4, 5, 6, 7)
  if p.lo != 6 or p.hi != 85 { return 4 }
  0
}
## arguments that are results of calls with stack arguments, the stack ones among them
c2 := fn(k : u64) -> u64 {
  ## q7(1, …, 1, 0) = 21; l9(0, …, 0, 1, 0, 0) = 10
  q7(k, k, k, k, k, q7(1, 1, 1, 1, 1, 1, 0), l9(0, 0, 0, 0, 0, 0, 1, 0, 0))
}
## legacy caller, IR callees
lc := fn() -> u64 {
  z : f64 = 2.0
  if q7(1, 1, 1, 1, 1, 1, 7) != 70 { return 1 }
  if q8(1, 1, 1, 1, 1, 1, 200, 0 - 5) != 211 { return 2 }
  0
}
main := fn() -> u64 {
  r1 := c1()
  if r1 != 0 { return r1 }
  ## 15 + 6 * 21 + 7 * 10 = 211
  if c2(1) != 211 { return 5 }
  r3 := lc()
  if r3 != 0 { return 10 + r3 }
  42
}
## expect: run 42
## The `ir_cross` row in scripts/e2e.sh keeps the legacy side legacy once the shared IR builds a float local.
