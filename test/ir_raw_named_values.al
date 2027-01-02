## Declarations §6.1: a name the program binds is what a call means, so a function value, a parameter and an overload
## set named like an instruction are called, and the instruction is not emitted.
mut g : u64 = 0
bump := fn() { g = g + 1 }
add := fn(a : u64) { g = g + a }
add2 := fn(a : u64, b : u64) { g = g + a * b }
notq := fn(a : u64) { g = g + a }
notq := fn(a : bool) { g = 99 }
param := fn(ret : fn(), c : bool) { if c { ret() } }
sys := fn(syscall : fn()) { syscall() }
one := fn(rax : u64) { negq := add; negq(rax) }
two := fn(rax : u64) { addq := add2; addq(rax, 3) }
esc := fn() { asm := add; asm(8) }
set := fn(rcx : u64) { notq(rcx) }
main := fn() -> u64 {
  param(bump, true)
  sys(bump)
  if g != 2 { return 1 }
  one(4)
  if g != 6 { return 2 }
  two(5)
  if g != 21 { return 3 }
  esc()
  if g != 29 { return 4 }
  set(13)
  g
}
## expect(x86_64): run 42
