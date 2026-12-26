## e2e / #1995 — `ptr(place)` of an element and of a field is the address of that place (Memory §4.1), so a
## write through the pointer reaches it and a read sees it: elements of a word and a byte array local, of
## an array parameter, of an array field, of a module global and of a local that shadows one; a struct
## element; a global's field.
S := struct { mut a : u64, mut b : u64 }
A := struct { n : u64, arr : [u64; 3] }
mut G : [u64; 3] = [1, 2, 3]
mut GS : S = S(a = 1, b = 2)
elem := fn(i : usize) -> u64 {
  mut xs : [u64; 3] = [10, 20, 30]
  p : ptr(mut u64) = ptr(mut xs[i])
  deref(p) = 7
  xs[0] + xs[1] + xs[2]
}
byte_ := fn(i : usize) -> u64 {
  bs : [u8; 4] = [1, 2, 3, 4]
  p := ptr(bs[i])
  u64(deref(p))
}
parm := fn(xs : [u64; 3], i : usize) -> u64 {
  p := ptr(xs[i])
  q : ptr([u64; 3]) = ptr(xs)
  ys : [u64] = q[0..2]
  deref(p) + ys[0]
}
inout := fn(in out xs : [u64; 3]) {
  p : ptr(mut u64) = ptr(mut xs[1])
  deref(p) = 50
}
glob := fn(i : usize) -> u64 {
  p : ptr(mut u64) = ptr(mut G[i])
  deref(p) = 9
  q := ptr(G[0])
  G[2] + deref(q)
}
shadow := fn(i : usize) -> u64 {
  G : [u64; 2] = [70, 80]
  p := ptr(G[i])
  deref(p)
}
gfld := fn() -> u64 {
  p : ptr(mut u64) = ptr(mut GS.b)
  deref(p) = 5
  GS.b
}
arrf := fn(i : usize) -> u64 {
  x := A(n = 1, arr = [4, 5, 6])
  p := ptr(x.arr[i])
  deref(p)
}
sel := fn(i : usize) -> u64 {
  xs : [S; 2] = [S(a = 1, b = 2), S(a = 3, b = 8)]
  p : ptr(S) = ptr(xs[i])
  p.a + p.b
}
main := fn() -> u8 {
  if elem(1) != 47 { return 1 }
  if byte_(2) != 3 { return 2 }
  if parm([5, 6, 7], 2) != 12 { return 3 }
  mut ys : [u64; 3] = [1, 2, 3]
  inout(ys)
  if ys[1] != 50 { return 4 }
  if glob(2) != 10 { return 5 }
  if shadow(1) != 80 { return 6 }
  if gfld() != 5 { return 7 }
  if arrf(2) != 6 { return 8 }
  if sel(1) != 11 { return 9 }
  42
}
## expect: run 42
