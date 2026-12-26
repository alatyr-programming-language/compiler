## expect: run 42
## Comments inside a body are kept, each beside the code it documents (Tooling §4.3.4, #397), and an
## argument keeps its `unchecked bitcast(T, v)`.
sink := fn(n : usize) -> u64 { u64(n) }
pick := fn(n : u64) -> u64 {
  ## above the first statement
  if n == 0 { # beside the header
    return 1    ## beside a return
    # last in a block
  }
  while n == 0 {
    # only a comment
  }
  mut i := n   # beside a binding

  ## after a blank line,
  ## in two lines
  while i > 100 { i -= 1 }  # beside a one-line block
  sum := i +   # beside an operator
    n
  s := "# {not a comment}"   # after a string that holds one
  return sum + s.len - 17
  ## last in the body
}
main := fn() -> u64 {
  m : isize = 0 - 1
  if sink(unchecked bitcast(usize, m)) != 18446744073709551615 { return 1 }
  pick(21)
}
## after the last declaration
