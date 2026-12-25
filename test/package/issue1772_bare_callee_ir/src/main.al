twice := fn(x : u64) -> u64 { x * 4 }
step := a::step
(half, dec) := b
pick := fn(x : u64) -> u64 { x + 1 }
pick := fn(x : u8) -> u64 { u64(x) }
low := fn(x : i32) -> i32 { x }
## #1774: a literal argument of a bare callee whose name several modules declare takes the parameter type
## of the callee this module binds: `twice`'s u64 here, and `low`'s i32 although `a` declares it over u64.
lits := fn() -> bool { twice(5000000000) == 20000000000 and low(-5) < 0 }
mine := fn(x : u64) -> u64 { twice(x) }
imported := fn(x : u64, y : u64, z : u64) -> u64 { step(x) + half(y) + dec(z) }
theirs := fn() -> u64 { b::useb(4) }
over := fn() -> u64 { pick(u8(3)) }
main := fn() -> u64 { if not lits() { return 1 }; mine(2) + imported(9, 8, 5) + theirs() + over() }
## Compiled alone (the corpus walk), this file names modules `a` and `b` it does not have.
## expect: reject
