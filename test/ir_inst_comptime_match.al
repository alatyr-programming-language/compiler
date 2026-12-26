## A `comptime match` over `typeinfo(T)`, over a scalar's kind, and a `comptime if` over such a test (Comptime
## §8.2), in the instances the shared IR builds (#1994): one list is selected per instance.
S := struct { x : u64, y : u64 }
E := enum { A, B(u64) }
kind := fn(T : type, v : T) -> u64 {
  mut r : u64 = 0
  comptime match typeinfo(T) {
    Struct(fs) => { r = 1 }
    Enum(_) => { r = 2 }
    Scalar(b, k) => comptime match k {
      Bool => { r = 3 }
      Int => { r = 4; if i64(v) < 0 { r = 5 } }
      _ => { r = 6 + u64(v) }
    }
    _ => { r = 9 }
  }
  r
}
tail := fn(T : type, v : T) -> u64 {
  comptime match typeinfo(T) {
    Scalar(_, _) => { return u64(v) }
    _ => { return size(T) }
  }
}
early := fn(T : type, v : T) -> u64 {
  comptime if (match typeinfo(T) { Struct(_) => true; _ => false }) { return 1 }
  comptime if not (match typeinfo(T) { Enum(_) => true; _ => false }) { return 2 } else { return 3 }
}
outer := fn(T : type, v : T) -> u64 { kind(T, v) * 10 + early(T, v) }
main := fn() -> u64 {
  s := S(x = 3, y = 4)
  e : E = E.B(7)
  i : i32 = -9
  if outer(S, s) != 11 { return 1 }
  if outer(E, e) != 23 { return 2 }
  if outer(bool, true) != 32 { return 3 }
  if outer(i32, i) != 52 { return 4 }
  if outer(u8, 5) != 112 { return 5 }
  if tail(u16, 300) != 300 { return 6 }
  if tail(S, s) != 16 { return 7 }
  42
}
## expect: run 42
