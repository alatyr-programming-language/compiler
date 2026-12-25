## Issue #1142 — only the manifest's `Package(…)` value names the components of a `Machine`. This `Package`
## is the program's own function, so the names were accepted and dropped: `b` and `c` changed places and
## the program ran to a wrong value.
sub3 := fn(m : u64, b : u64, c : u64) -> u64 { m + b - c }
Package := fn(x : u64) -> u64 { x }
main := fn() -> u64 {
  Machine : u64 = 40
  Package(x = Machine.sub3(c = 1, b = 3))
}
## expect: reject "takes its arguments by position; `name = value` is not supported here [module reject_package_fn_named_arg, at line 8"
