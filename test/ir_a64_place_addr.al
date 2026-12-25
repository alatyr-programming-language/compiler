## #2215 — in `aarch64-ir` the whole program is built at one layout, so the address of a view's data
## (`v.ptr`), of an array element (`ptr(w[i])`, checked as the load `w[i]` is) and of a struct field
## (`ptr(s.n)`) is built. Before, each was refused, because a legacy reader may step a narrow array by
## another stride (#1734, #1995).
## 10 + (300 + 400 - 690) + (2 + 20) = 42.
## expect: run 42
S := struct { data : [u8; 4], tail : u16, n : u64 }

first := fn(v : Slice(u8)) -> u64 { u64(deref(v.ptr)) }
half := fn(p : ptr(u16)) -> u64 { u64(deref(p)) }
word := fn(p : ptr(u64)) -> u64 { deref(p) }

halves := fn(i : usize) -> u64 {
  w : [u16; 4] = [100, 200, 300, 400]
  half(ptr(w[i])) + half(ptr(w[3])) - 690
}

fields := fn() -> u64 {
  s := S(data = [1, 1, 1, 1], tail = 2, n = 20)
  half(ptr(s.tail)) + word(ptr(s.n))
}

main := fn() -> u64 {
  first(bytes("\n")) + halves(2) + fields()
}
