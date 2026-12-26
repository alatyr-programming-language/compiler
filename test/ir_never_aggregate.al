## Epic #1992 — a branch that never returns beside a branch that gives a struct, an enum, a `str` or an array
## (Control Flow §3, §4): the value is the other branch's. Case 0 takes none of the calls and answers 42;
## `never_cases_test` of scripts/e2e.sh rewrites `which` and expects case `k` to end with status 100 + `k`.
##
## Parent 75cd941c (x86_64): the build is refused, "an aggregate `if`/`match` branch value of an unsupported
## shape", at the local of `text_local`.
## expect(x86_64): run 42
S := struct { a : u64, b : u64 }
which := fn() -> u64 { 0 }

result := fn(k : u64) -> S { if k > 3 { S(a = k, b = 1) } else { exit(101) } }
local := fn(k : u64) -> u64 {
  s := if k > 3 { S(a = k, b = 1) } else { exit(102) }
  s.a
}
text := fn(k : u64) -> str { if k > 3 { "abc" } else { exit(103) } }
text_local := fn(k : u64) -> u64 {
  s := if k > 3 { "abcd" } else { exit(104) }
  s.len
}
first_text := fn(k : u64) -> u64 {
  s : str = if k < 4 { exit(105) } else { "abcde" }
  s.len
}
array := fn(k : u64) -> u64 {
  xs : [u64; 2] = if k > 3 { [k, 1] } else { exit(106) }
  xs[0] + xs[1]
}
maybe := fn(k : u64) -> Option(u64) { if k > 3 { Option(u64).Some(k) } else { exit(107) } }

picked := fn(k : u64) -> u64 {
  if k == 1 {
    s := result(1)
    return s.a
  }
  if k == 2 { return local(1) }
  if k == 3 {
    t := text(1)
    return t.len
  }
  if k == 4 { return text_local(1) }
  if k == 5 { return first_text(1) }
  if k == 6 { return array(1) }
  if k == 7 { return maybe(1).unwrap() }
  0
}

## `print` keeps its caller with the legacy emitter, so it stands apart.
started := fn() { print("start\n") }

main := fn() -> u64 {
  started()
  if picked(which()) != 0 { return 1 }
  s := result(5)
  t := text(5)
  if s.a != 5 or s.b != 1 or local(6) != 6 { return 2 }
  if t.len != 3 or text_local(5) != 4 or first_text(5) != 5 { return 3 }
  if array(7) != 8 or maybe(8).unwrap() != 8 { return 4 }
  42
}
