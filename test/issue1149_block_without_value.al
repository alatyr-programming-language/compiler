## Issue #1149 / Grammar §3.1, Control Flow §3 — a block whose last statement is a declaration has no
## value, so it cannot be the branch of a value `match`.
## expect: reject "is a VALUE but GIVES NONE"
main := fn() -> u64 {
  x : Option(u64) = Option(u64).None
  y : u64 = match x {
    Some(c) => { c }
    None => {
      z := 1
      w := z + 1
    }
  }
  y
}
