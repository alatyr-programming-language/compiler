- **An `f32` in memory is built by the shared IR on x86_64 (#1992).** Struct fields, enum payloads, array and
  slice elements, `out` / `in out` places and values behind a pointer hold the four bytes of the single. A
  struct of two `f32` fields sharing a word now reads back the values stored in it.
