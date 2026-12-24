## IR #1705: a fixed array local of ENUM elements, and an UNANNOTATED array literal of struct literals,
## both one frame object of `N * stride` bytes (Types §6.4). The enum array is built zeroed first, then
## element by element; `xs[i] = v` evaluates the index, then the value, then checks the index.
Shape := enum { Dot, Line(u32), Box(u16, u16) }
Pt := struct { x : u16, y : u16 }
area := fn(s : Shape) -> u64 {
  match s {
    Shape::Dot => { 1 }
    Shape::Line(n) => { u64(n) }
    Shape::Box(w, h) => { u64(w) * u64(h) }
  }
}
## #1343: `ys := xs` infers the array type (Declarations §3.2), so `ys[i]` indexes the copy: integer
## elements, enum elements, and a copy that stays separate from its source.
C := enum { R, G, B }
copy_ints := fn() -> u64 {
  xs : [u64; 2] = [7, 42]
  ys := xs
  ys[1]
}
copy_enums := fn() -> u64 {
  xs : [C; 2] = [C.B, C.G]
  ys := xs
  match ys[0] { R => { return 1 }; G => { return 2 }; B => { return 42 } }
  3
}
copy_separate := fn() -> u64 {
  mut xs : [u64; 2] = [7, 42]
  ys := xs
  xs[1] = 5
  ys[1]
}
main := fn() -> u64 {
  if copy_ints() != 42 { return 101 }
  if copy_enums() != 42 { return 102 }
  if copy_separate() != 42 { return 103 }
  mut ss : [Shape; 3] = [Shape.Dot, Shape.Line(5), Shape.Box(2, 3)]
  mut r : u64 = 0
  mut k : usize = 0
  loop {
    if k == ss.len { break }
    r = r + area(ss[k])                   ## 1 + 5 + 6 = 12
    k = k + 1
  }
  k = 0
  ss[k] = Shape.Box(4, 5)                 ## 20
  ss[2] = ss[1]                           ## 5
  r = r + area(ss[0]) + area(ss[2])       ## 12 + 20 + 5 = 37
  ps := [Pt(x = 1, y = 2), Pt(x = 3, y = 4)]
  mut j : usize = 1
  r + u64(ps[j].x) + u64(ps[0].y) - u64(ps.len) + 2   ## 37 + 3 + 2 - 2 + 2 = 42
}
## expect: run 42
