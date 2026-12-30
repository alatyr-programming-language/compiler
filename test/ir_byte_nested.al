## #1992: a struct with a byte-array field has the byte layout of Types §6.1, and so has the struct that
## holds it: the child is read, written, replaced and copied at its own bytes, and its neighbours keep theirs.
I := struct { a : u8, h : [u8; 3], c : u8 }
O := struct { t : u8, i : I, u : [u8; 2], k : u32 }
main := fn() -> u64 {
  mut o := O(t = 1, i = I(a = 2, h = [3, 4, 5], c = 6), u = [7, 8], k = 70000)
  if o.t != 1 or o.i.a != 2 or o.i.h[2] != 5 or o.i.c != 6 or o.u[0] != 7 or o.k != 70000 { return 1 }
  if size(O) != 12 or size(I) != 5 { return 2 }
  o.i.c = 255
  if o.u[0] != 7 or o.i.h[2] != 5 or o.i.c != 255 { return 3 }
  o.i.h[1] = 99
  if o.i.h[0] != 3 or o.i.h[1] != 99 or o.i.h[2] != 5 { return 4 }
  o.i = I(a = 7, h = [1, 1, 1], c = 9)
  if o.u[0] != 7 or o.t != 1 or o.i.a != 7 or o.i.c != 9 or o.i.h[1] != 1 { return 5 }
  c := o.i
  if c.c != 9 or c.h[0] != 1 { return 6 }
  42
}
## expect: run 42
