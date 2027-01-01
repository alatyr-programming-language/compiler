## #2584 / Functions §5.4: the arguments of a call are evaluated in the order written; naming one fixes only
## which parameter it binds. Each call below names its arguments in another order than the callee's parameters,
## and `tick` counts, so parameter order gives other digits. Every result was 12 for 21 (132: 123).
mut N : u64 = 0
tick := fn() -> u64 { N = N + 1 ; N }
start := fn() { N = 0 }

two := fn(a : u64, b : u64) -> u64 { a * 10 + b }
three := fn(a : u64, b : u64, c : u64) -> u64 { a * 100 + b * 10 + c }
## a default the call leaves out, and one it does not
dflt := fn(a : u64, b : u64, c : u64 = 0) -> u64 { a * 10 + b + c }
gen := fn(T : type, a : T, b : T) -> T { a * 10 + b }

main := fn() -> u64 {
  if two(b = tick(), a = tick()) != 21 { return 1 }
  start()
  if three(a = tick(), c = tick(), b = tick()) != 132 { return 2 }
  start()
  ## written over several lines, with a comment between the arguments
  r := two(
    b = tick(),   ## first, whatever a = says
    a = tick()
  )
  if r != 21 { return 3 }
  start()
  if dflt(b = tick(), a = tick()) != 21 { return 4 }
  start()
  if gen(T = u64, b = tick(), a = tick()) != 21 { return 5 }
  start()
  ## a named call as an argument of another: the inner `b` runs first
  if three(c = two(b = tick(), a = tick()), a = tick(), b = 0) != 321 { return 6 }
  start()
  ## a read beside an effect: `N` is read before `tick` changes it
  if two(b = N, a = tick()) != 10 { return 7 }
  start()
  ## in parameter order, and with one effect only, nothing changes
  if two(a = tick(), b = tick()) != 12 { return 8 }
  start()
  if two(b = 5, a = tick()) != 15 { return 9 }
  42
}
## expect: run 42
