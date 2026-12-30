## #2584 / Functions §5.1, §5.4: `t[5]` is past the end of the array the parameter holds, so it traps, before or after what
## the default of `a` does. A position is known to be good only by the array's length. The call was built.
mut N : u64 = 0
tick := fn() -> u64 { N = N + 1 ; N }
two := fn(a : u64 = tick(), b : u64) -> u64 { a * 10 + b }
past := fn(t : [u64; 2]) -> u64 {
  two(b = t[5])
}
main := fn() -> u64 { past([1, 2]) }
## expect: reject "leaves parameter `a` to its default, which would run before a written argument" "at line 7"
