## #2274 (Types §4.5, Functions §1.4, MOD-3): a value receiver whose method takes `ptr([mut] R)` is passed
## by the address of its own place, so the method's write is the caller's. The receivers here are a local,
## a field, and a pointer, which is the exact match and goes as it is; `issue2274_receiver_binding.al` has
## a `match` binding and an enum. The shared IR refused every one but the pointer.
H := struct { b : u64, c : u64 }
W := struct { a : u64, h : H }

total := fn(h : ptr(H)) -> u64 { deref(h).b + deref(h).c }
raise_b := fn(h : ptr(mut H), k : u64) { deref(h).b = deref(h).b + k }

local := fn() -> u64 {
  mut h := H(b = 1, c = 2)
  h.raise_b(4)
  h.total()
}
field := fn() -> u64 {
  mut w := W(a = 100, h = H(b = 1, c = 2))
  w.h.raise_b(5)
  w.h.total() + w.a - 100
}
through := fn(p : ptr(mut H)) -> u64 {
  p.raise_b(3)
  p.total()
}

## 7 + 8 + 27
main := fn() -> u64 {
  mut q := H(b = 22, c = 2)
  local() + field() + through(ptr(mut q))
}
## expect: run 42
