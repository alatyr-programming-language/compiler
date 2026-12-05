## e2e / #1995 — the shared IR builds `ptr(xs)` of a whole array local: its frame object's address.
##
## Memory §4.3: `ptr` and `deref` are inverse on a memory-resident place; Types §6.4: element `i` of
## `[T; N]` sits at the array's address plus `i * stride`. Before #1995 the builder refused every such
## `ptr(xs)` (`expr AddrOf`) and x86_64 emitted the function through the legacy path.
##
## Only a 1- or 8-byte element is admitted (`ib_arr_addr_agreed`), the stride every legacy reader of the
## pointee uses too. `copy_in` stays legacy (a whole array out of `deref(p)`), so it reads an IR-laid-out
## array through the pointer. `bump` writes through a pointer into `ws`, and `alias` sees the write.
## `bytes_at` reads a byte through a pointer into the middle of `bs` (a `deref` narrower than a word);
## `inferred` takes the address of an unannotated array local.
##
## 42 means every check held. Each miss owns its own code from 100 up.
copy_in := fn(p : ptr([u64; 3])) -> u64 {
  v : [u64; 3] = deref(p)
  v[0] + v[2]
}
bump := fn(p : ptr(mut u64), d : u64) { deref(p) = deref(p) + d }

words := fn() -> u64 {
  mut ws : [u64; 3] = [30, 99, 12]
  copy_in(ptr(ws))
}
alias := fn() -> u64 {
  mut ws : [u64; 3] = [1, 5, 3]
  h := unchecked bitcast(usize, ptr(mut ws))
  bump(unchecked bitcast(ptr(mut u64), h + 8), 37)
  ws[1]
}
bytes_at := fn() -> u64 {
  bs : [u8; 4] = [1, 2, 40, 4]
  h := unchecked bitcast(usize, ptr(bs))
  q : ptr(u8) = unchecked bitcast(ptr(u8), h + 2)
  u64(deref(q)) + u64(bs[3]) - 2
}
inferred := fn() -> u64 {
  xs := [u64(40), u64(2)]
  h := unchecked bitcast(usize, ptr(xs))
  q : ptr(u64) = unchecked bitcast(ptr(u64), h + 8)
  xs[0] + deref(q)
}
main := fn() -> u8 {
  if words() != 42 { return 100 }
  if alias() != 42 { return 101 }
  if bytes_at() != 42 { return 102 }
  if inferred() != 42 { return 103 }
  42
}
## expect: run 42
