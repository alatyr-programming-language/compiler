## #2031: `w = lsw(w)`, where `lsw` returns a struct of eight words or more and permutes its argument.
## The result is the reversed value, so `w.i` is 1 after the call and the program answers 42
## (Functions §4.1: an `in` aggregate is passed by reference to a copy, so the callee cannot see its
## own result being written). Both functions hold a float local, which kept them on the legacy x86_64
## emitter until the shared IR built one (#1992). That emitter handed `w`'s address to the callee as the hidden result pointer and as the
## argument, so the callee read words it had already overwritten: x86_64 answered 9. It now refuses
## the shape, located; the shared IR builds both functions, and answers 42. The aarch64 and riscv64 emitters
## answered 9 too; they write such a result into a scratch block and copy it to `w` after the call.
W := struct {
  a : u64,
  b : u64,
  c : u64,
  d : u64,
  e : u64,
  f : u64,
  g : u64,
  h : u64,
  i : u64,
}

lsw := fn(w : W) -> W {
  z : f64 = 1.0
  W(a = w.i, b = w.h, c = w.g, d = w.f, e = w.e, f = w.d, g = w.c, h = w.b, i = w.a)
}

main := fn() -> u64 {
  z : f64 = 1.0
  mut w := W(a = 1, b = 2, c = 3, d = 4, e = 5, f = 6, g = 7, h = 8, i = 9)
  w = lsw(w)
  if w.i != 1 {
    return w.i
  }
  42
}
## expect: run 42
