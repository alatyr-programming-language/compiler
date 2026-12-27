- **`alatyr aarch64-ir` calls `@extern` functions (#2208).** At most eight integer, `bool` or pointer parameters
  and such a result, by the target's C ABI. A program with such a call also emits every `@export("name")`
  function. Refused are an export C could not call that way or that the verb cannot emit, two symbols of one
  name, a signature type whose name the program declares twice, and an `@extern` with an `@abi` other than `c`
  or `aapcs64`. A function that called an `@extern` one was refused.
