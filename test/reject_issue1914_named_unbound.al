## #1914 / Functions §2.3, §5.1: a named call that leaves a parameter without a default unbound is
## refused, located at the call: `b` has no default and is not named. It was refused with no location.
add := fn(a : u64, b : u64, c : u64 = 1) -> u64 { a + b + c }
main := fn() -> u64 {
  add(a = 41)
}
## expect: reject "leaves parameter `b` unbound" "at line 5"
