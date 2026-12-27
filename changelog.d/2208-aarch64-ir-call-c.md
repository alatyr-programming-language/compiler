- **`alatyr aarch64-ir` calls `@extern` functions (#2208).** At most eight integer, `bool` or pointer parameters
  and such a result, by the target's C ABI. A program with such a call also emits every `@export`ed function, and
  one C could not call that way is refused; so are two symbols of one name, and an `@extern` with an `@abi`
  other than `c` or `aapcs64`. A function that called an `@extern` one was refused.
