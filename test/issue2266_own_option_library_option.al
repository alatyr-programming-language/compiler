## Issue #2266, Modules §3 — a program's own `Option` and the library's in one program: `base::result::ok`
## returns the library's, whose module writes that name, and the program's `Option(i32)` stays its own.
## Its variants stand in another order, so reading one as the other does not answer 42.
Option := fn(T : type) -> type { enum { Some(T), None, Unknown } }
main := fn() -> i32 {
  r := Result(i32, i32).Ok(40)
  k := base::option::unwrap_or(i32, base::result::ok(i32, i32, r), 7)
  o := Option(i32).Some(2)
  match o {
    Some(v) => { v + k }
    None => { 1 }
    Unknown => { 2 }
  }
}
## expect: run 42
