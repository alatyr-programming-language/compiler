- **`alatyr aarch64-ir` calls `@extern` functions (#2208).** At most eight integer, `bool` or pointer parameters
  and such a result, by the target's C ABI. The verb also emits every `@export`ed function and refuses two
  symbols of one name. A function that called an `@extern` one was refused.
