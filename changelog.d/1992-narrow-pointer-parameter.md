- **`deref` moves the width of the pointee, however the pointer was reached** (#549, #1992, Types §6.4). Where a
  function holds a float local, and on aarch64 and riscv64, a load or store through a `ptr` to a type narrower
  than a word moved a whole word unless the pointer was spelled in one of a few ways: through a parameter, a copy,
  a field, another pointer or an alias it took the neighbours of an array element for its high bytes, or
  overwrote them. The address of a local byte array in such a function on x86_64 also pointed one word too low.
