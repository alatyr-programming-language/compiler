## #1862: a pointer-to-pointer `bitcast` (Types §4.4, Memory §4.4) is one word unchanged, built by the
## shared IR: a record's address as a byte pointer (`as_byte`), a byte offset off it as a word pointer
## (`as_word`), and the same pointee (`same`). Each result is written or read through, so a wrong address
## answers a wrong sum.
R := struct { mut a : u64, mut b : u64 }
as_byte := fn(p : ptr(mut R)) -> ptr(mut u8) { unchecked bitcast(ptr(mut u8), p) }
as_word := fn(p : ptr(mut u8), i : usize) -> ptr(mut u64) { unchecked bitcast(ptr(mut u64), p + i * 8) }
as_rec := fn(p : ptr(mut u8)) -> ptr(mut R) { unchecked bitcast(ptr(mut R), p) }
same := fn(p : ptr(mut R)) -> ptr(mut R) { unchecked bitcast(ptr(mut R), p) }
get := fn(p : ptr(mut u64)) -> u64 { deref(p) }
set := fn(p : ptr(mut u64), v : u64) { deref(p) = v }
sum := fn(p : ptr(mut R)) -> u64 { p.a + p.b }
main := fn() -> u64 {
  mut r := R(a = 30, b = 1)
  b := as_byte(same(ptr(mut r)))
  set(as_word(b, 1), 12)
  if get(as_word(b, 0)) != 30 { return 1 }
  if get(as_word(b, 1)) != 12 { return 2 }
  sum(as_rec(b))
}
## expect: run 42
