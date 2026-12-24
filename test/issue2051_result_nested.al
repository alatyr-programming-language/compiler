## #2051 / Control Flow §2.1, §5.1 — a `match` with a payload literal is the function's result through the
## branches of a tail `if` and the arms of a returned `match` as well. Those forms were refused as if the
## function used the value. `void` is a statement in a nested block, whose value nothing reads.
## expect: run 42
S := struct { a : u64, b : u64, c : u64 }
mk := fn(x : u64) -> S { S(a = x, b = x + 1, c = x + 2) }
in_if := fn(o : Option(u64), c : bool) -> S {
  if c {
    match o { Some(1) => mk(10); Some(2) => mk(20); _ => mk(30) }
  } else {
    mk(40)
  }
}
in_arm := fn(o : Option(u64), c : Option(u64)) -> S {
  return match c {
    None => mk(50)
    Some(7) => match o { Some(1) => mk(60); _ => mk(70) }
    _ => mk(80)
  }
}
mut G : u64 = 0
set := fn(v : u64) { G = v }
void := fn(o : Option(u64), c : bool) {
  if c {
    match o { Some(1) => set(1); _ => set(5) }
    G = G + 0
  }
}
bad := fn(s : S, want : u64) -> u64 { if s.a == want and s.b == want + 1 and s.c == want + 2 { 0 } else { 1 } }
main := fn() -> u64 {
  one := Option(u64).Some(1)
  two := Option(u64).Some(2)
  sev := Option(u64).Some(7)
  non := Option(u64).None
  mut e : u64 = 0
  e += bad(in_if(one, true), 10) + bad(in_if(two, true), 20) + bad(in_if(sev, true), 30)
  e += bad(in_if(non, true), 30) + bad(in_if(one, false), 40)
  e += bad(in_arm(one, non), 50) + bad(in_arm(one, sev), 60) + bad(in_arm(two, sev), 70)
  e += bad(in_arm(non, sev), 70) + bad(in_arm(one, one), 80)
  void(one, true)
  if G != 1 { e += 1 }
  void(non, true)
  if G != 5 { e += 1 }
  42 + e
}
