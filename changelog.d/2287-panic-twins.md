- **`panic` writes its message on aarch64 and riscv64** (#2287, Stdlib §4) and exits 1, in a function the
  shared IR builds. It made x86_64's system calls there, so the message was lost and the program ended in a
  trap. In a function the legacy emitters still build, a generic instance or a `@test` body among them, it
  traps without the message as before.
