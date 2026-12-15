## #2125 slice 1: a function with more than six parameters is selected from the shared IR on x86_64,
## reading the seventh and later from the caller's stack (FN-10, ABI appendix §2: SysV, the seventh at
## 16(%rbp), each later one eight bytes higher). `p7`, `p8` and `p9` are IR-built callees; `main`
## calls each with more than six arguments, which the selector does not push yet (slice 2), so `main`
## stays on the legacy emitter and this is the legacy-caller to IR-callee direction. The parent refused
## all three callees at their parameter count. Odd and even stack counts, narrow and signed stack
## parameters (re-canonicalized at entry) and a pointer on the stack are each read once.
P := struct { a : u64, b : u64 }
## Each position has its own weight, so a swapped or shifted slot changes the sum.
p7 := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64) -> u64 {
  a + 2 * b + 3 * c + 4 * d + 5 * e + 6 * f + 7 * g
}
## two stack parameters, narrow: `g` a byte, `h` a negative 32-bit value
p8 := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u8, h : i32) -> u64 {
  mut s : u64 = a + b + c + d + e + f + u64(g)
  if h < 0 { s = s + u64(0 - h) }
  s
}
## three stack parameters, a pointer among them, and an inner call of six arguments
p9 := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, q : ptr(P), h : u64) -> u64 {
  pv : P = deref(q)
  inner(a, b, c, d, e, f) + 10 * g + pv.a - pv.b + 100 * h
}
inner := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64) -> u64 { a + b + c + d + e + f }
main := fn() -> u64 {
  ## 1 + 2 + 3 + 4 + 5 + 6 + 7 * 7 = 70
  r7 := p7(1, 1, 1, 1, 1, 1, 7)
  if r7 != 70 { return 1 }
  ## 6 + 200 + 5 = 211
  r8 := p8(1, 1, 1, 1, 1, 1, 200, 0 - 5)
  if r8 != 211 { return 2 }
  pp := P(a = 9, b = 4)
  ## 21 + 30 + 5 + 100 = 156
  r9 := p9(1, 2, 3, 4, 5, 6, 3, ptr(pp), 1)
  if r9 != 156 { return 3 }
  42
}
## expect: run 42
