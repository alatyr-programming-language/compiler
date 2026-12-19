## #1914 / Functions §5.2: a named argument binds the parameter of that name, so a name the callee does
## not declare binds nothing and the call is refused, located: `add` has no parameter `c`. It was
## refused with no location.
add := fn(a : u64, b : u64 = 10) -> u64 { a + b }
main := fn() -> u64 {
  add(a = 32, c = 1)
}
## expect: reject "the named argument `c` matches no parameter" "at line 6"
