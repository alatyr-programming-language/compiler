## #2584 / Functions §5.4, Declarations §6.1: a name is what it is bound to, not what it looks like. `SliceP` is a
## pointer, so `s.x` is a load that `bump` changes, and `bits8` is a parameter or a local, so its call is an effect.
## Each was taken for a form whose value nothing can change, and the call answered 13 and 12.
Pt := struct { x : u64, y : u64 }
SliceP := ptr(mut Pt)
mut g : Pt = Pt(x = 2, y = 0)
bump := fn(p : ptr(mut Pt)) -> u64 { p.x = p.x + 1 ; 1 }
two := fn(a : u64, b : u64) -> u64 { a * 10 + b }

mut N : u64 = 0
tick := fn() -> u64 { N = N + 1 ; N }
up := fn(x : u64) -> u64 { N = N + 1 ; N }
of_param := fn(bits8 : fn(u64) -> u64) -> u64 { two(b = bits8(5), a = tick()) }
of_local := fn() -> u64 {
  bits16 := up
  two(b = bits16(5), a = tick())
}

main := fn() -> u64 {
  s : SliceP = ptr(mut g)
  if two(b = s.x, a = bump(ptr(mut g))) != 12 { return 1 }
  if of_param(up) != 21 { return 2 }
  N = 0
  if of_local() != 21 { return 3 }
  42
}
## expect: run 42
