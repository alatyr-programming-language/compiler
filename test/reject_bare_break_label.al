## `break o` names the `loop` whose value is used and gives none (Control Flow §7.1, §7.2). The bare `break`
## above it leaves the inner loop, which has no value to give.
main := fn() -> u64 {
  mut i : u64 = 0
  x : u64 = @label(o) loop {
    loop { i += 1; if i > 3 { break } }
    while true { break o }
    break 42
  }
  x
}
## expect: reject "a BARE `break` out of a `loop` whose value is used" "at line 7"
