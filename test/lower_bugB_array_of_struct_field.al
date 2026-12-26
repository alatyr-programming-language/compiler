## The struct array field of a pointee, `deref(p).cells[i].m`: the element's address is the pointer's, plus the
## field's offset, plus `i` strides (Types §6.1, §6.4). x86_64 answers 30 from the shared IR (#1992). The legacy
## emitter has only the form rooted at a local (`struct_array_of_struct_field.al`) and refuses this one by a
## controlled panic, never a silent 0; the other targets trap.
Cell := struct { m : u64, n : u64 }
Box := struct { pad : u64, cells : [Cell; 3] }
main := fn() -> u64 {
  mut b := Box(pad=1, cells=[Cell(m=10,n=1), Cell(m=20,n=2), Cell(m=30,n=3)])
  p := ptr(mut b)
  u64(deref(p).cells[2].m)
}
## expect(x86_64): run 30
