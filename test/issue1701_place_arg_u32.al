## #1701 — Functions §2.3: a place argument for an `out` / `in out` parameter is a mutable place of the
## MATCHING type. `lo` is a `u32` and `put` takes `in out x : u64`, so the call is ill-formed and is due
## a located refusal at the call. On the parent `check` accepted it and the 8-byte store overran `lo`
## into `hi`: x86_64 trapped 132 on the overflow of `hi + 39`, where a refusal was due.

put := fn(in out x : u64) { x = 0 - 1 }

main := fn() -> u8 {
  mut lo : u32 = 2
  mut hi : u32 = 3
  put(lo)
  u8(hi + 39)
}
## expect: reject "type mismatch" "at line 11"
