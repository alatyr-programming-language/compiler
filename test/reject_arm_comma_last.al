## Issue #1528 — Grammar §3.7 (SYN-8): a `,` is not an arm separator. The comma after the last arm is refused too.
main := fn() -> u64 {
  n : u64 = 2
  match n { 1 => 5; _ => 42, }
}
## expect: reject "NOT AN ARM SEPARATOR" "at line 4"
