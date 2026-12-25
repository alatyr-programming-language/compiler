## A `return` that ends its line is bare (Grammar §2.6), and a body with a result `-> T` is left by
## `return <value>` (Functions §3.4, Control Flow §7.3): the value on the next line is another statement.
next := fn(v : u64) -> u64 {
  return
  v + 1
}
main := fn() -> u64 { next(41) }
## expect: reject "a BARE `return` in a body with a result" "at line 4"
