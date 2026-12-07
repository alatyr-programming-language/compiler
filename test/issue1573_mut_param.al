## #1573 — a parameter spelled with a leading `mut`. Grammar §3.6 admits only `[in] [comptime] name : T`
## and `(out | in out) name : T` (Functions §2.1: the directions are `in`, `out`, `in out`), so the
## program is ill-formed and is due a located refusal on its line. On the parent the compiler itself died
## with SIGILL (rc 132) in `check` and in every build: the parameter loop read the keyword as the name
## and stepped over the real name as the colon.

g := fn(mut ys : [u64]) -> u64 {
  ys[0]
}

main := fn() -> u64 {
  a : [u64; 1] = [42]
  g(a)
}
## expect: reject "a parameter takes no" "at line 7"
