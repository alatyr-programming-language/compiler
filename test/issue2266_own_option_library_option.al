## Issue #2266, Modules §3 — a program's own `Option` and the library's in one program:
## `base::str::parse_uint` returns the library's, whose module writes that name, and the program's
## `Option(u64)` stays its own. Its variants stand in another order, so reading one as the other does not
## answer 42.
Option := fn(T : type) -> type { enum { Some(T), None, Unknown } }
main := fn() -> u64 {
  mut k : u64 = 7
  p := base::str::parse_uint("40")
  match p { Some(n) => { k = n }; None => {} }
  o := Option(u64).Some(2)
  match o {
    Some(v) => { v + k }
    None => { 1 }
    Unknown => { 2 }
  }
}
## expect: run 42
