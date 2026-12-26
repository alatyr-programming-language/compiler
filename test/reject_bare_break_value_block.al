## The bare `break` stands in a branch of a value `match`, and leaves the `loop` around it, whose value is
## used (Control Flow §3, §7.2); the block of the branch is no loop of its own.
main := fn() -> u64 {
  mut i : u64 = 0
  x := loop {
    i += 1
    v := match i {
      3 => {
        i += 1
        break
      }
      _ => i
    }
    if v == 9 { break 42 }
  }
  x
}
## expect: reject "a BARE `break` out of a `loop` whose value is used" "at line 10"
