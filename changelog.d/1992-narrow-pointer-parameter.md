- **`deref` of a parameter of type `ptr(u8)`, `ptr(i8)` or `ptr(bool)` reads that one element** (#1992, Types
  §6.4). In a function with a float local on x86_64, and in such functions on aarch64 and riscv64, it read a
  whole word, so a pointer to an element of an array gave the element and its neighbours as one number.
