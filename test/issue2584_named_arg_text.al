## #2584 / Functions §5.2: the names of a named call are the ones the parser read, whatever the arguments hold. They
## were found again by a scan of the source text, which a bracket in a string argument led past the end of the
## program (the compiler crashed), and a comment between the arguments became a name.
diff := fn(a : str, b : u64) -> u64 { if a.len == 4 { b } else { 1 } }
sub := fn(a : u64, b : u64) -> u64 { a - b }
put := fn(in out r : u64, a : u64, b : u64) { r = a * 10 + b }
main := fn() -> u64 {
  ## an `in out` parameter is a place, in whatever position its argument is written
  mut x : u64 = 0
  put(b = 1, a = 2, r = x)
  if x != 21 { return 1 }
  n := sub(   ## the smaller one, b = 3
    b = 3,
    ## then the larger, a = 5
    a = 5
  )
  diff(b = 40, a = "x(,y") + n
}
## expect: run 42
