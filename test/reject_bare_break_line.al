## A `break` that ends its line is bare (Grammar §2.6), and a `loop` whose value is used takes it from its
## `break <value>` exits (Control Flow §3, §7.2): the 42 on the next line is another statement.
main := fn() -> u64 {
  x := loop {
    break
    42
  }
  x
}
## expect: reject "a BARE `break` out of a `loop` whose value is used" "at line 5"
