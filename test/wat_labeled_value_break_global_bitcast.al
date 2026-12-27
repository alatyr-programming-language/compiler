## Issue #44 safety residual: a global pointer-target `bitcast` must not pass the scalar named-value
## admission through the global literal path.
## Failure-first baseline on amendment parent PR #77 HEAD d73558abe38b4d89794ee68fbb02d92da25e67b7:
## x86_64=4, WAT=4. After the fix x86_64 remained 4 while WAT failed loudly with 134.
## #2579: `G`'s initializer is a constant expression of the parse tree, not of the source text, so every
## target gives `G` a cell of that word and answers 4.
G := unchecked bitcast(ptr(u64), 4)

main := fn() -> u64 {
  x := @label(outer) loop {
    loop { break outer G }
    break 0
  }
  unchecked bitcast(u64, x)
}
## expect: run 4
