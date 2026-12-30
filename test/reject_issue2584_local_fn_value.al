## #2584 / Declarations §6.1: the parameter `diff` hides the function of its name, so the call is one of a function
## value. The names were matched to the hidden function's parameters.
diff := fn(a : u64, b : u64) -> u64 { a - b }
use := fn(diff : fn(u64, u64) -> u64) -> u64 {
  diff(b = 2, a = 44)
}
add := fn(a : u64, b : u64) -> u64 { a + b }
main := fn() -> u64 { use(add) }
## expect: reject "named arguments in a call of the local function value `diff`" "at line 5"
