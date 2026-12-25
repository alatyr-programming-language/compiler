## An instance whose call passes its own type parameter on (#1994), in the shared IR: the argument is what the
## outer instance is bound to, also where the inner generic calls its own parameter by the same name, and
## `size(T)` asks about it too.
S := struct { x : u64, y : u64 }
E := enum { A, B(u64) }
size_of := fn(T : type, v : T) -> usize { size(T) }
id := fn(T : type, v : T) -> T { v }
wrap := fn(T : type, v : T) -> T { id(T, v) }
## The outer's `T` is another type than the inner's own `T`: the argument is the outer's.
swap2 := fn(T : type, U : type, a : T, b : U) -> U { id(U, b) }
both := fn(U : type, T : type, a : U, b : T) -> usize { size_of(U, a) * 10 + size_of(T, b) }
main := fn() -> u64 {
  a : u8 = 200
  b : u32 = 70000
  if wrap(u8, a) != 200 { return 1 }
  if wrap(u32, b) != 70000 { return 2 }
  s := wrap(S, S(x = 3, y = 4))
  if s.x * 10 + s.y != 34 { return 3 }
  if swap2(u8, u32, a, b) != 70000 { return 4 }
  if swap2(u32, u8, b, a) != 200 { return 5 }
  if both(u8, u32, a, b) != 14 { return 6 }
  if size_of(S, s) != 16 { return 7 }
  c : i16 = -5
  if i64(wrap(i16, c)) != -5 { return 8 }
  42
}
## expect: run 42
