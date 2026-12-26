## A bare `return` in a branch of a value `if` leaves the function, whose `-> u64` it does not write
## (Functions §3.4); the value of the block does not stand in for it.
pick := fn(v : u64) -> u64 {
  w := if v == 0 {
    k := v + 1
    return
  } else {
    d := v * 2
    d
  }
  w
}
main := fn() -> u64 { pick(21) }
## expect: reject "a BARE `return` in a body with a result" "at line 6"
