## #1478: a field of an element of a fixed array whose elements are built by calls. The element type
## comes from the declared `[S2; 2]` (Types §6.1, §6.4), not from the first element's shape. 5 + 7 = 12.
S2 := struct { a : u64, b : u64 }
mk := fn(x : u64) -> S2 { S2(a = x, b = 1) }
main := fn() -> u64 {
  arr : [S2; 2] = [mk(5), mk(7)]
  arr[0].a + arr[1].a
}
## expect: run 12
