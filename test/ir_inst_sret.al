## #1992: a generic instance whose result has eight words or more is emitted from the shared IR on x86_64.
## Such a result travels through the hidden result pointer, which takes the first argument register, when
## the result is the first type parameter at a struct that wide (`mk`, `same`).
## `seven` stays in registers, one word below. `spill` has more arguments than the registers left.
## `ir_cross` splits caller and callee between the two emitters, so both must use the same convention.
W7 := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64 }
W8 := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64 }

seven := fn(T : type, x : u64) -> T { W7(a = x, b = 2, c = 3, d = 4, e = 5, f = 6, g = x + 1) }
mk := fn(T : type, x : u64) -> T { W8(a = x, b = 2, c = 3, d = 4, e = 5, f = 6, g = 7, h = x + 1) }
same := fn(T : type, v : T) -> T { v }
spill := fn(T : type, a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64) -> T {
  W8(a = a, b = b, c = c, d = d, e = e, f = f, g = g, h = f - g)
}
main := fn() -> u64 {
  s := seven(W7, 10)
  if s.a != 10 or s.b != 2 or s.g != 11 { return 1 }
  m := mk(W8, 20)
  if m.a != 20 or m.b != 2 or m.h != 21 { return 2 }
  v := same(W8, m)
  if v.a != 20 or v.g != 7 or v.h != 21 { return 3 }
  p := spill(W8, 1, 2, 3, 4, 5, 90, 48)
  if p.a != 1 or p.e != 5 or p.f != 90 or p.g != 48 { return 4 }
  p.h
}
## expect: run 42
