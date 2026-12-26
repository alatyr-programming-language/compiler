## One exit of the `loop` has a value and the other, `break;`, has none (Control Flow §3, §7.2).
main := fn() -> u64 {
  mut i : u64 = 0
  x := loop {
    i += 1
    if i == 3 { break; }
    if i == 9 { break 42 }
  }
  x
}
## expect: reject "a BARE `break` out of a `loop` whose value is used" "at line 6"
