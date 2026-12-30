## #2584 / Functions §5.1, Operators OP-12: an index is unsigned, so its name is usually declared with a type. An
## immutable one given a literal, a loop up to it and a loop up to the length of an array stay inside the array, so
## the default cannot be told from running first. Each of these calls was refused.
mut N : u64 = 0
seven := fn() -> u64 { N = N + 1 ; 7 }
two := fn(a : u64 = seven(), b : u64) -> u64 { a * 10 + b }

main := fn() -> u64 {
  t : [u64; 3] = [1, 2, 3]
  k : usize = 1
  if two(b = t[k]) != 72 { return 1 }
  n : usize = 2
  mut s : u64 = 0
  for i in 0..n { s = s + two(b = t[i]) }
  if s != 143 { return 2 }
  s = 0
  for i in 0..t.len { s = s + two(b = t[i]) }
  if s != 216 { return 3 }
  42
}
## expect: run 42
