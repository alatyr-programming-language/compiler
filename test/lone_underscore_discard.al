## Issue #1529 — Grammar §2.2, §3.1 (SYN-9): the two uses the lone `_` keeps. It discards any number of
## times in one scope and as a procedure's last element, and it is the wildcard pattern, of a whole value
## and of a payload; `_x` is an ordinary identifier. 20 + 1 + 1 + 10 + 10 = 42.
mut N : u64 = 20
bump := fn() -> u64 { N = N + 1 ; N }
last := fn() { _ := bump() }
kind := fn(x : u64) -> u64 { match x { 1 => 0  _ => 10 } }
some := fn(o : Option(u64)) -> u64 { match o { Some(_) => 10  None => 0 } }
main := fn() -> u64 {
  _ := bump()
  last()
  o := Option(u64).Some(3)
  _x := some(o)
  N + kind(7) + _x
}
## expect: run 42
