## #1706: `ptr(B)` of a constant computed from another names its static storage (Memory §2.3), which holds
## the constant's value at its own width: `K` is 44, not 300. Its read answered a frame slot (173 for 90).
## `Q` is computed from literals alone; its read by name and its read through its address are one cell's.
K : u8 = unchecked (200 + 100)
B := K + 1
Q : u64 = 1000 / 7
through := fn() -> u64 { p := ptr(B) ; u64(deref(p)) }
named := fn() -> u64 { u64(B) }
quot := fn() -> u64 { p := ptr(Q) ; deref(p) * 1000 + Q }
main := fn() -> u64 {
  if through() != 45 or named() != 45 { return through() + named() }
  if quot() != 142142 { return 2 }
  42
}
## expect: run 42
