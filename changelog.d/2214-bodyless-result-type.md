- **An `@extern` or `@abi(syscall)` declaration may have a result type like `ptr(T)` (#2214).** The parser took
  its first token as the whole type and refused the rest.
