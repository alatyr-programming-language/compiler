## `size` and `align` of types that are no kernel scalar, folded by the shared IR (epic #1992; Types §6).
## expect: run 42
Pair := struct { a : u64, b : u64 }
Tight := @packed struct { a : u8, b : u32 }
Box := struct (T : type) { v : T, n : u64 }

main := fn() -> i32 {
  xs : [u32; 5] = [1, 2, 3, 4, 5]
  if size([u16; 3]) != 6 { return 1 }
  if align([u16; 3]) != 2 { return 2 }
  if size([Pair; 3]) != 48 { return 3 }
  if size((u8, u32)) != 8 { return 4 }
  if align((u8, u32)) != 4 { return 5 }
  if size(Tight) != 5 { return 6 }
  if align(Tight) != 1 { return 7 }
  if size(Box(u64)) != 16 { return 8 }
  if size(Slice(u8)) != 16 { return 9 }
  if align(Slice(u8)) != 8 { return 10 }
  if size(xs) != 20 { return 11 }
  if align(xs) != 4 { return 12 }
  if size(str) != 16 { return 13 }
  42
}
