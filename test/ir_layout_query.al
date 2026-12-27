## expect: run 42
## `size` and `align` of operands the shared IR builder does not lay out itself: a tuple with a narrow component,
## an array type, a union, a view, an instance, an `Option` of a pointer (#1992). Each is a type
## the legacy fold lays out as Types §6 says; the others stay refused (`narrow_layout_query_held_test`).
U := union { a(u64), b(u64) }
P := struct { a : u8, b : u32 }
G(T) := struct { v : T, w : u64 }
Z := struct {}

in_inst := fn(T : type) -> usize { size(Option(T)) }

main := fn() -> u64 {
  mut ok := true
  if size((u64, u8)) != 16 or size((u8, u8)) != 2 or align((u8, u32)) != 4 or size((P, u8)) != 12 { ok = false }
  if size([u8; 5]) != 5 or size([u16; 5]) != 10 or size([u64; 5]) != 40 or size([P; 2]) != 16 { ok = false }
  if size([u64; 0]) != 0 or size(Z) != 0 or align(Z) != 1 { ok = false }
  if size(U) != 8 or align(U) != 8 or size(Slice(u8)) != 16 or align(Slice(u8)) != 8 { ok = false }
  if size(G(u8)) != 16 or align(G(u8)) != 8 { ok = false }
  if in_inst(u64) != 16 or in_inst(str) != 24 or in_inst(ptr(u64)) != 8 { ok = false }
  if ok { 42 } else { 1 }
}
