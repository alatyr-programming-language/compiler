## #2584 / Functions §2.1, §5.4: the element `t[k]` handed to an `in out` parameter does not exist, which is found where
## the argument is written: before `stop` runs. It was found after, and `stop` ended the program with 7.
stop := fn() -> u64 { exit(7) ; 1 }
add := fn(a : u64, in out b : u64) -> u64 { b = b + a ; b }
main := fn() -> u64 {
  mut t : [u64; 2] = [1, 2]
  k : u64 = 5
  add(b = t[k], a = stop())
}
## expect: trap
