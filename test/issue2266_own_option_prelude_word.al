## Issue #2266 — a program's own `Option` beside words that load a prelude module: `max` is a local here
## and `clamp` a field. The whole prelude used to come with the word, less its `option` module, and the
## rest of it did not check: `invalid at line 42 in base__result`.
Option := fn(T : type) -> type { enum { Some(T), None, Unknown } }
R := struct { clamp : i32 }
main := fn() -> i32 {
  max : i32 = 3
  r := R(clamp = 4)
  o := Option(i32).Some(35)
  match o {
    Some(v) => { v + max + r.clamp }
    None => { 1 }
    Unknown => { 2 }
  }
}
## expect: run 42
