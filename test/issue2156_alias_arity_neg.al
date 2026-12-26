## #2156 / Functions §5.1 — a call through an alias that leaves a parameter without an argument is refused like
## the direct call, as a method call too. It was accepted and answered 4.
two := fn(a : u64, b : u64) -> u64 { a + b }
z := two
main := fn() -> u64 {
  x : u64 = 4
  x.z()
}
## expect: reject "needs an argument (Functions §2.3, §5.1) at line 7"
