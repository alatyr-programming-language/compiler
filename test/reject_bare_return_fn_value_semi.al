## `return;` inside a `fn` value with a result, in a function without one (Functions §3.4).
mut N : u64 = 0
set := fn() {
  g := fn(v : u64) -> u64 { return; v + 1 }
  N = g(41)
}
main := fn() -> u64 { set(); N }
## expect: reject "a BARE `return` in a body with a result" "at line 4"
