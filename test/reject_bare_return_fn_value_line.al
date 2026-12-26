## A `fn` value is a body of its own: the `return` that ends its line leaves this one's `-> u64` unwritten
## (Functions §3.4). `main` itself returns a value.
main := fn() -> u64 {
  g := fn(v : u64) -> u64 {
    return
    v + 1
  }
  return g(41)
}
## expect: reject "a BARE `return` in a body with a result" "at line 5"
