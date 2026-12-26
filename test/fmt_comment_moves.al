## expect: run 42
## A trailing comment moves to the first output line of the line fmt expands (Tooling §4.3.4, TOOL-26).
## The construct left on a later line has no comment, so it is wrapped by width at once; on the first
## line, beside the comment, it stays as written.
E := enum { A, B }
long_name_of_a_function := fn(a : u64) -> u64 { a }
sub := fn(a : u64, b : u64) -> u64 { a - b }
tail := fn() -> u64 { sub(long_name_of_a_function(11111111111111111), long_name_of_a_function(11111111111111069)) } # tail
f := fn(e : E, c : bool) -> u64 {
  mut y : u64 = 0
  if c { y = sub(long_name_of_a_function(2222222222222222222), long_name_of_a_function(2222222222222222221)) } # block
  y += 1; y += sub(long_name_of_a_function(3333333333333333333), long_name_of_a_function(3333333333333333332)) # second
  y += match e { A => sub(long_name_of_a_function(4444444444444444444), long_name_of_a_function(4444444444444444443)); B => 2 } # arm
  y += sub(long_name_of_a_function(5555555555555555555), long_name_of_a_function(5555555555555555554)) # stays
  y
}
main := fn() -> u64 {
  if tail() != 42 { return 1 }
  if f(E.A, true) != 5 { return 2 }
  42
}
