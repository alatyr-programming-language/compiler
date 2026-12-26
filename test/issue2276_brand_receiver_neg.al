## Issue #2276 / Type System §5.4, §4.3: two brands of one struct are two types, so a receiver of the one does
## not fill a slot of the other.
H := struct { b : u64, c : u64 }
W := struct { z : u64, h : H }
K := brand(H)
L := brand(H)
get := fn(h : ptr(K)) -> u64 { 41 }
f := fn(h : L) -> u64 { h.get() }
main := fn() -> u64 { h := H(b = 40, c = 2) ; f(unchecked bitcast(L, h)) }
## expect: reject "type mismatch" "at line 8"
