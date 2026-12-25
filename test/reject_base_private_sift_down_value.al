## Issue #535 — naming a private function by its path as a VALUE is refused like the call of it
## (Modules §3): on the parent `check` accepted line 7 and the linker failed on the missing symbol.
## Line 6 calls the PUBLIC `sort` of the same module, so the module is loaded and only the private name
## is refused.
main := fn() -> u64 {
  mut arr : [u64; 3] = [3, 1, 2]; base::slice::sort(u64, arr[0..3])
  f := base::slice::sift_down
  42
}
## expect: reject "check: invalid" "at line 7"
