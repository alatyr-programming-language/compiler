## #2584 / Functions §5.1, §5.4: `a` is left to a default that runs a function and stands before the written `b`,
## which runs one too. Which of the two runs first the specification does not say (spec #290), so the call is
## refused rather than given one of the two answers.
mut N : u64 = 0
tick := fn() -> u64 { N = N + 1 ; N }
two := fn(a : u64 = tick(), b : u64) -> u64 { a * 10 + b }
main := fn() -> u64 {
  two(b = tick())
}
## expect: reject "leaves parameter `a` to its default, which would run before a written argument" "at line 8"
