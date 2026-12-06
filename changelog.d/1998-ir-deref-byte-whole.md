- The shared IR reads a BYTE-tier struct pointee whole, `t := deref(p)`, where the struct has a direct
  `[u8; N]` field or only scalar fields with one narrower than a word (#1998; Types §6.1): a copy of
  the pointee's §6.1 image into a fresh local, read at its §6.1 field offsets, as every legacy reader
  of such a pointee reads it. x86_64 and wasm select such a function from the IR; aarch64 and riscv64
  keep it on their legacy emitters (#1727). A field reached through such a pointer and a `@packed`
  pointee are still not built by the IR. PATCH.
- The shared IR closes a value `if` whose one branch diverges (`else { panic(…) }`) as a match arm's
  body; it used to leave the region open, and the IR verifier failed the build with an internal error
  (`IR verify V7`). PATCH.
