## #2584 / Functions §5.1: a part of an immutable value at a constant position is as fixed as the value: the length of
## text whose type is not written, an element of a nested array, a field of an element. So are the variant of an enum
## and a `match` over such values. Each call was refused.
seven := fn() -> u64 { 7 }
num := fn(a : u64 = seven(), b : u64) -> u64 { a * 10 + b }
Pt := struct { x : u64, y : u64 }
Color := enum { Red, Blue }
flag := fn(a : u64 = seven(), b : bool) -> u64 { if b { a * 10 + 2 } else { a } }

main := fn() -> u64 {
  s := "abc"
  if num(b = s.len) != 73 { return 1 }
  t : [[u64; 2]; 2] = [[1, 9], [2, 3]]
  if num(b = t[1][0]) != 72 { return 2 }
  p : [Pt; 2] = [Pt(x = 1, y = 1), Pt(x = 2, y = 3)]
  if num(b = p[1].x) != 72 { return 3 }
  e := Color.Blue
  if flag(b = e == Color.Blue) != 72 { return 4 }
  n : u64 = 2
  if num(b = match n { 2 => { 4 }; _ => { 5 } }) != 74 { return 5 }
  42
}
## expect: run 42
