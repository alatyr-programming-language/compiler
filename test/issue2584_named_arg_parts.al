## #2584 / Functions §5.1: a part of an immutable value at a constant position is as fixed as the value: the length of
## text whose type is not written, an element of an array, a field of an element. So is a `match` over such values. Each
## call was refused. A nested array and the variant of an enum are in `issue2584_named_arg_nested`.
seven := fn() -> u64 { 7 }
num := fn(a : u64 = seven(), b : u64) -> u64 { a * 10 + b }
Pt := struct { x : u64, y : u64 }

main := fn() -> u64 {
  s := "abc"
  if num(b = s.len) != 73 { return 1 }
  t : [u64; 3] = [1, 9, 2]
  if num(b = t[2]) != 72 { return 2 }
  p : [Pt; 2] = [Pt(x = 1, y = 1), Pt(x = 2, y = 3)]
  if num(b = p[1].x) != 72 { return 3 }
  n : u64 = 2
  if num(b = match n { 2 => { 4 }; _ => { 5 } }) != 74 { return 4 }
  42
}
## expect: run 42
