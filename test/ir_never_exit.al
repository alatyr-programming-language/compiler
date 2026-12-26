## Epic #1992 — a call that never returns (`exit`, Stdlib §4.2; its type is `Never`) ends the block it stands in
## (Control Flow §3), and a branch that ends in one gives no value and constrains no type. The shared IR builds
## the call, and a trap after it, in every position below. Case 0 takes none of the calls and answers 42;
## `never_cases_test` of scripts/e2e.sh rewrites `which` and expects case `k` to end with status 100 + `k`, after
## the line that `main` prints.
##
## Parent 75cd941c (x86_64): the same answers from the legacy emitter; every function here was refused.
## expect(x86_64): run 42
which := fn() -> u64 { 0 }

tail_if := fn(k : u64) -> u64 { if k > 3 { k } else { exit(101) } }
arm := fn(k : u64) -> u64 {
  x := match k {
    1 => { k }
    2 => { exit(102) }
    _ => { k + 1 }
  }
  x + 1
}
both := fn(k : u64) -> u64 {
  v : u64 = if k > 3 { exit(103) } else { exit(104) }
  v
}
turns := fn(k : u64) -> u64 {
  mut i : u64 = 0
  while i < 9 {
    if i == k { exit(105) }
    i = i + 1
  }
  i
}
payload := fn(o : Option(u64)) -> u64 {
  match o {
    Some(v) => { v }
    None => { exit(106) }
  }
}
same := fn(T : type, x : T, ok : bool) -> T {
  if ok { return x }
  exit(107)
}
after := fn(k : u64) -> u64 {
  if k > 3 { return k }
  exit(108)
  tail_if(1)
}
nothing := fn(k : u64) {
  match k {
    1 => { exit(109) }
    2 => {}
    _ => { exit(110) }
  }
}
inside := fn(k : u64) -> u64 {
  mut i : u64 = 0
  loop {
    if i > 20 { exit(111) } else { i = i + k }
    if i == 9 { break }
  }
  i
}
half := fn(k : f64) -> f64 { if k > 3.0 { k } else { exit(112) } }
argument := fn(k : u64) -> u64 { tail_if(exit(113)) + k }
right_and := fn(k : u64) -> u64 {
  if k > 3 and exit(114) { return 1 }
  k
}
right_or := fn(k : u64) -> u64 {
  if k > 3 or exit(115) { return k }
  1
}
condition := fn(k : u64) -> u64 {
  while exit(116) { nothing(2) }
  k
}

picked := fn(k : u64) -> u64 {
  if k == 1 { return tail_if(1) }
  if k == 2 { return arm(2) }
  if k == 3 { return both(5) }
  if k == 4 { return both(1) }
  if k == 5 { return turns(5) }
  if k == 6 { return payload(Option(u64).None) }
  if k == 7 { return same(u64, 1, false) }
  if k == 8 { return after(1) }
  if k == 9 { nothing(1) }
  if k == 10 { nothing(9) }
  if k == 11 { return inside(2) }
  if k == 12 { if half(1.0) > 2.0 { return 1 } }
  if k == 13 { return argument(1) }
  if k == 14 { return right_and(4) }
  if k == 15 { return right_or(1) }
  if k == 16 { return condition(1) }
  0
}

## `print` keeps its caller with the legacy emitter, so it stands apart.
started := fn() { print("start\n") }

main := fn() -> u64 {
  started()
  if picked(which()) != 0 { return 1 }
  nothing(2)
  if tail_if(4) != 4 or arm(1) != 2 or arm(5) != 7 { return 2 }
  if turns(9) != 9 or payload(Option(u64).Some(3)) != 3 { return 3 }
  if same(u64, 9, true) != 9 or after(4) != 4 { return 4 }
  if inside(3) != 9 or half(4.0) != 4.0 { return 5 }
  if right_and(1) != 1 or right_or(7) != 7 { return 6 }
  42
}
