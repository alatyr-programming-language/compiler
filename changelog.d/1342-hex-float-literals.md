- **A hexadecimal floating-point literal builds on x86_64 (#1342).** `0x1.8p+1` reached the assembler as
  written, which the assembler refuses; the compiler now writes the bits of its value.
