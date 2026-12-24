- **An `out` / `in out` argument must be a place of the parameter's own primitive type** (#1700,
  Functions §2.3). A `u32` place given to `in out x : u64` was accepted and the callee wrote 8 bytes through
  4; it is now a `type mismatch` at the argument, for a local, a field and an array element. A by-value
  argument still widens.
  A field place takes its type from the struct's own declaration, so another module's struct of the same
  name does not decide it, and a program's own `u16 := u64` is `u64`.
