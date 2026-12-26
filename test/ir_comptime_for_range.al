## `comptime for i in lo .. hi` builds the body once per value on the shared IR: in an ordinary function and in
## an instance, with constant bounds, one range inside another, and a member count (#1994).
## expect: exit 42
P := struct { a : u64, b : u64, c : u64 }
N : u64 = 4
HALF : u64 = N / 2
HALF_I : i64 = 2

sum := fn(x : u64) -> u64 {
  mut r : u64 = x
  comptime for i in 0 .. N { r = r + i }
  r
}
nest := fn() -> i64 {
  mut r : i64 = 0
  comptime for i in 1 .. 4 {
    comptime for j in 0 .. HALF_I { r = r + i * 10 + j }
  }
  r
}
down := fn() -> i64 {
  mut r : i64 = 0
  comptime for i in 0 - 2 .. 1 { r = r + i }
  r
}
first := fn(xs : Slice(u64), want : u64) -> u64 {
  comptime for i in 0 .. HALF { if xs[i] == want { return i } }
  N
}
count := fn(T : type, x : T) -> u64 {
  mut r : u64 = 0
  comptime for i in 0 .. typeinfo(T).n { r = r + 1 }
  r
}

main := fn() -> i32 {
  if sum(1) != 7 { return 1 }
  if nest() != 123 { return 2 }
  if down() != 0 - 3 { return 3 }
  xs : [u64; 3] = [5, 6, 7]
  if first(xs[0 .. 3], 6) != 1 { return 4 }
  if first(xs[0 .. 3], 7) != 4 { return 5 }
  if count(P, P(a = 1, b = 2, c = 3)) != 3 { return 6 }
  42
}
