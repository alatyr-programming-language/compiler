## e2e / issue #1230 — a UFCS call whose receiver's type the compiler does not read is refused.
##
## `mut v := b.items` copies a `Vec(T)` out of a field of a generic struct. The receiver lookup reads a
## binding's annotation, a call's declared result, another local it copies and a struct field's declared
## type; it does not put the type argument of `B(u32)` in place of the `T` that field is declared with.
## A guess would store the `Vec(u32)` at another stride and give a silent wrong value. Types §4.5 infers
## `T` from the receiver's type. Where that type is not read the call must be refused at its line, and
## the explicit form `vec::push(u32, ptr(v), x)` stays expressible.
##
## Expected: the build is rejected at the `v.push` line, leaving no artifact.
vec := alloc::vec
sys_mmap := @abi(syscall) fn(num : usize, addr : usize, len : usize, prot : usize, flags : usize, fd : usize, off : usize) -> isize
B := fn(T : type) -> type { struct { items : vec::Vec(T) } }

main := fn() -> u64 {
  r := unchecked sys_mmap(std::sysno::MMAP, 0, 65536, 3, 34, bitcast(usize, 0 - 1), 0)
  mut ar := arena_over(unchecked bitcast(ptr(mut bits8), bitcast(usize, r)), 65536)
  b := B(u32)(items = vec::new(u32, ptr(ar)))
  mut v := b.items
  s0 := v.push(40)
  s1 := v.push(2)
  c1 : u32 = vec::at(u32, ptr(v), 1)
  if u64(c1) != 2 { return 100 }
  42
}
## expect: reject "cannot be inferred from its receiver"
