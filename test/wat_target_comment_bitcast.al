## Issue #44 safety residual: target-type comments are not source delimiters. A fake closing bracket in
## a `bitcast` target comment must not let the global alias enter scalar named-value admission.
## Failure-first baseline on amendment parent PR #77 HEAD 9dea57583aafa9e2362751a0324b42e853685d2b:
## x86_64=4, WAT=4. After the fix x86_64 remained 4 while WAT failed loudly with 134.
## #2579: `G`'s initializer is a constant expression of the parse tree, not of the source text, so every
## target gives `G` a cell of that word and answers 4.
G := unchecked bitcast(
  ## fake unmatched close ) in target comment
  ptr(u64),
  4
)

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
