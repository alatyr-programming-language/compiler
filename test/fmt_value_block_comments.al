## expect: run 42
## A comment in a branch of a value `match`, `if` or block stays beside the code it documents
## (Tooling §4.3.4, #397; the blocks are #1149's).
pick := fn(n : u64) -> u64 {
  y := match n {   # beside the match
    ## above an arm
    1 => {   # beside an arm
      ## first in an arm
      q := n * 10   # beside a binding
      q   # beside the value
      ## last in an arm
    }
    2 => 7   # beside a bare arm
    _ => {
      if n == 9 { return 5 }
      n
    }
    ## last in the match
  }
  z := if y > 9 {
    # first in a branch
    t := y + 1
    t
    # before else
  } else if y == 7 {   # beside else if
    k := y + 2
    k
  } else {   # beside else
    m := y
    # above the value
    m
    # end of else
  }
  w := {
    # first in a block
    a := z
    a + 1
    # end of the block
  }
  # after the block
  w
}
main := fn() -> u64 {
  if pick(1) != 12 { return 1 }
  if pick(2) != 10 { return 2 }
  if pick(9) != 5 { return 3 }
  if pick(4) != 5 { return 4 }
  42
}
