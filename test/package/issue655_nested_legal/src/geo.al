Pair := struct { lo : u64, hi : u64 }
helper := fn() -> u64 { return 20 }
mk := fn() -> Pair { return Pair(lo = 8, hi = 14) }
## expect: reject
