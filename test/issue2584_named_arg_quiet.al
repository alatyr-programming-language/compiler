## #2584 / Functions §5.1, §5.4: where no order of the arguments can be told from another, a named call is an
## ordinary one. An immutable local, an `in` parameter and a part of one keep their value while a default runs; the
## size of a type is a constant; and a parameter with the callee's own name is a parameter like any other. Each of
## these calls was refused.
mut N : u64 = 0
tick := fn() -> u64 { N = N + 1 ; N }
seven := fn() -> u64 { N = N + 1 ; 7 }
Pt := struct { x : u64, y : u64 }

two := fn(a : u64 = seven(), b : u64) -> u64 { a * 10 + b }
wide := fn(a : usize = size(u64), b : u64) -> u64 { u64(a) * 10 + b }
own := fn(b : u64, own : u64) -> u64 { own * 10 + b }

of_param := fn(q : u64) -> u64 { two(b = q) }

main := fn() -> u64 {
  n : u64 = 2
  if two(b = n) != 72 { return 1 }
  if of_param(3) != 73 { return 2 }
  p : Pt = Pt(x = 4, y = 5)
  if two(b = p.y) != 75 { return 3 }
  t : [u64; 2] = [6, 7]
  if two(b = t[1]) != 77 { return 4 }
  N = 0
  if wide(b = tick()) != 81 { return 5 }
  N = 0
  if own(own = tick(), b = tick()) != 12 { return 6 }
  42
}
## expect: run 42
