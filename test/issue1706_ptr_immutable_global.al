## e2e / #1706 — `ptr(G)` of a module global declared without `mut` is the address of its static storage.
##
## Memory §4.4: such a place yields `ptr(T)`; §4.3: `deref(ptr(G))` reads `G`; §2.3: a module
## global has static storage, so every `ptr(G)` in the program is one address. x86_64 inlined such a
## global and gave it no cell, so the address was a frame slot. Each case answers its own code when wrong.
P := struct { a : u64, b : u64 }
g : u64 = 2
inferred := 3
small : u8 = 250
neg : i32 = -7
yes : bool = true
pair : P = P(a = 11, b = 12)
table := [20, 21, 22]
mut m : u64 = 5

there := fn() -> ptr(u64) { ptr(g) }
sum := fn(p : ptr(P)) -> u64 { deref(p).a + deref(p).b }
at := fn(p : ptr([i64; 3])) -> i64 { deref(unchecked bitcast(ptr(i64), unchecked bitcast(usize, p) + 16)) }
bump := fn(p : ptr(mut u64)) { deref(p) = deref(p) + 1 }

main := fn() -> u8 {
  p := ptr(g)
  if deref(p) != 2 { return 1 }
  if p != there() { return 2 }
  if deref(ptr(inferred)) != 3 { return 3 }
  if deref(ptr(small)) != 250 { return 4 }
  if deref(ptr(neg)) != -7 { return 5 }
  if not deref(ptr(yes)) { return 6 }
  if sum(ptr(pair)) != 23 { return 7 }
  if at(ptr(table)) != 22 { return 8 }
  bump(ptr(mut m))
  if m != 6 or deref(ptr(m)) != 6 { return 9 }
  u8(deref(p) + 40)
}
## expect: run 42
