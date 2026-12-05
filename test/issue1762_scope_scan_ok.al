## Issue #1762 — scope cases that must stay accepted (reviews of #2007): char literals `'{'`/`'"'` and
## `#` comments in a closed block that shadows `pick`, and a `for` variable of the same name. The lambda
## cases are in issue1762_lambda_scope_ok.al: a block-local shadow and a lambda in one function crash at
## run on the parent too (#2008).
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  mut c : u64 = 1
  if c == 1 {
    pick : u64 = 5
    k : char = '{'
    q : char = '"'
    # open { and don't say "hi
    c = pick - 4
  }
  pick(38) + c + looped()
}
## A `for` variable named `pick`, in a function of its own: beside the block-local `pick` above, the
## legacy x86 emitter crashes at run (#2008's class).
looped := fn() -> u64 {
  mut s : u64 = 0
  for pick in 0..3 { s += u64(pick) }
  pick(0) + s - 2
}
## expect: run 42
