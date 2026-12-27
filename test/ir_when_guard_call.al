## expect: run 42
## #1992 (Comptime §7.1): a call to a generic behind a `when` guard. The guard is folded for the instance
## the call names; true admits it, and the shared IR builds the call and the instance.
P := struct { a : u64, b : u64 }
small := fn(T : type) -> bool { size(T) <= 8 }
fits := fn(T : type, x : u64) -> u64 when size(T) <= 8 { x + size(T) }
mid := fn(T : type, x : u64) -> u64 when small(T) and not (size(T) <= 2) { x }
either := fn(K : type, V : type, x : u64) -> u64 when size(V) >= 16 or size(K) == 1 { x }
same := fn(T : type, v : T) -> T when size(T) <= 16 { v }
twice := @inline fn(T : type, x : T) -> T when size(T) == 8 { x + x }
outer := fn(T : type, x : u64) -> u64 { fits(T, x) + mid(T, 1) }
main := fn() -> u64 {
  mut s : u64 = fits(u64, 1) + fits(u32, 2)
  s = s + mid(u32, 3) + either(u8, u8, 4) + either(u64, P, 5)
  s = s + same(P, P(a = 6, b = 1)).a + u64(same(u8, 1))
  if outer(u64, 0) != 9 { return 1 }
  if twice(u64, 4) != 8 { return 2 }
  s + 8
}
