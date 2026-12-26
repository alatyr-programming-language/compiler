## Comptime §7.5 (CT-11): `comptime if verify.checked` keeps its first branch in a checked body and its
## `else` inside `unchecked`. The shared IR refused every function that asked.
guarded := fn(i : u64, n : u64) -> u64 {
  mut r : u64 = 1
  comptime if verify.checked { if i >= n { return 100 } }
  comptime if verify.checked { r = r + i } else { r = 200 }
  r
}
open_coded := fn(i : u64) -> u64 {
  mut r : u64 = 1
  unchecked {
    comptime if verify.checked { r = 200 } else { r = r + i }
  }
  r
}
early := fn(i : u64) -> u64 {
  comptime if verify.checked { return i } else { return 200 }
}

## 100 - 66 + 5 + 3
main := fn() -> u64 { guarded(9, 9) - 66 - early(3) + guarded(4, 9) + open_coded(5) }
## expect: run 42
