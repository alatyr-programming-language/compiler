- The shared IR builds a function with an immutable BYTE-tier struct parameter — a struct with a direct
  `[u8; N]` field, or only scalar fields with one narrower than a word (#2000; Types §6.1): the
  parameter arrives as the address of the caller's §6.1 image, as x86_64's legacy callers pass it, and
  is copied into a local of the struct's size, read at its §6.1 field offsets. x86_64 selects such a
  function from the IR; aarch64, riscv64 and wasm keep it on their legacy emitters, whose callers do
  not always pass the §6.1 image (#2018, #169). An `out` / `in out`
  such parameter, a `@packed` one, and passing a BYTE-tier argument from an IR-built caller are still
  not built by the IR. PATCH.
