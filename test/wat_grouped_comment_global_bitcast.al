## Issue #44 safety residual: grouped global aliases with target and value-gap comments must remain
## outside the scalar named-value admission, even when the break expression adds `+ 0`.
## Failure-first baseline on amendment parent PR #77 HEAD 8412a7fdac8015f3b92c67b82c43b9b3a31af0b1:
## x86_64=4, WAT=4. After the fix x86_64 remained 4 while WAT failed loudly with 134.
## #2579: `G`'s initializer is a constant expression of the parse tree, not of the source text, so every
## target gives `G` a cell of that word and answers 4.
G := unchecked bitcast( ## target )
  ptr(u64),
  # value-gap )
  (4)
)

main := fn() -> u64 {
  x := @label(outer) loop {
    loop {
      break outer (G + 0)
    }
    break 0
  }
  unchecked bitcast(u64, x)
}
## expect: run 4
