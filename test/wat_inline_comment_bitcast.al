## Issue #44 safety residual: an inline line comment after the bitcast comma must not hide the value
## boundary or fake target delimiters from source-aware pointer-target rejection.
## Failure-first baseline on amendment parent PR #77 HEAD cb2a8432fc60428d5e4e02efd3a7257e2ae69970:
## x86_64=4, WAT=4. After the fix x86_64 remained 4 while WAT failed loudly with 134.
## #2579: `G`'s initializer is a constant expression of the parse tree, not of the source text, so every
## target gives `G` a cell of that word and answers 4.
G := unchecked bitcast(ptr(u64), # inline gap comment ) ]
 4)

main := fn() -> u64 {
  x := @label(outer) loop {
    loop {
      break outer G
    }
    break 0
  }
  unchecked bitcast(u64, x)
}
## expect: run 4
