## expect: run 42
## A library name that several library modules declare: `unwrap` and `unwrap_or` are functions of `base::option`
## and of `base::result`. The shared IR builder takes the one whose parameters fit the arguments (#1992).
E := enum { X, Y(u64) }
P := struct { a : u64, b : u64 }

bump := fn(in out n : u64) -> Option(u64) {
  n = n + 1
  if n % 2 == 0 { return Option(u64).None }
  Option(u64).Some(n)
}
## both owners in one instance
either := fn(T : type, o : Option(T), r : Result(T, u8), d : T) -> T { unwrap_or(T, o, unwrap_or(T, u8, r, d)) }

main := fn() -> u64 {
  mut ok := true
  if unwrap(u64, Option(u64).Some(20)) != 20 { ok = false }
  if unwrap(u64, u8, Result(u64, u8).Ok(22)) != 22 { ok = false }
  p := unwrap(P, Option(P).Some(P(a = 3, b = 4)))
  if p.a != 3 or p.b != 4 { ok = false }
  if unwrap(i32, Option(i32).Some(-5)) / 2 != -2 { ok = false }
  if either(u64, Option(u64).None, Result(u64, u8).Err(1), 9) != 9 { ok = false }
  if either(u32, Option(u32).None, Result(u32, u8).Ok(8), 9) != 8 { ok = false }
  ## each argument is evaluated once
  mut n : u64 = 0
  mut s : u64 = 0
  while n < 6 { s = s + unwrap_or(u64, bump(n), 10) }
  if n != 6 or s != 39 { ok = false }
  if ok { 42 } else { 1 }
}
