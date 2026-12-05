- The shared IR builds functions that return, or call a function returning, a struct wider than eight
  words, and x86_64 selects them with its legacy hidden result pointer convention for a struct of eight
  words or more, so IR-built and legacy functions call each other either way (#1813). aarch64, riscv64
  and wasm keep such functions on their legacy emitters. PATCH.
- `standard_type_byte_size` and `layout_type_size_bytes` answer an enum its size (8 bytes a word) in a
  seed-built compiler too. The frozen seed emitted `return enum_layout(...).size` as 0, so a struct
  with an enum field read as not word-granular and the IR builder declined it. The seed-forms row is
  `call_sret_field_return` (#1813). PATCH.
