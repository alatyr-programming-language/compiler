## expect: run 42
## A bare `break` or `return` inside a branch of a value `match`, `if` or block (#1149) leaves the user's own
## loop or function, not the block: it stays well-formed where that loop is a statement and that function has
## no result (Control Flow §3, §7.2; Functions §3.4).
mut N : u64 = 0
sum_to := fn(n : u64) -> u64 {
  mut s : u64 = 0
  mut i : u64 = 0
  while true {
    i += 1
    v := match i / (n + 1) {
      1 => {
        s += 1
        break
      }
      _ => {
        q := i * 2
        q
      }
    }
    s += v
  }
  s
}
inner := fn() -> u64 {
  x := loop {
    mut k : u64 = 0
    loop {
      k += 1
      w := if k == 3 {
        N += 1
        break
      } else {
        t := k + 1
        t
      }
      N += w
    }
    break N + k
  }
  x
}
add := fn(v : u64) {
  w := if v == 0 {
    N += 100
    return
  } else {
    d := v * 2
    d
  }
  N += w
}
main := fn() -> u64 {
  if sum_to(4) != 21 { return 1 }
  if inner() != 9 { return 2 }
  add(4)
  if N != 14 { return 3 }
  add(0)
  if N != 114 { return 4 }
  42
}
