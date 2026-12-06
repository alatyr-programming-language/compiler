- The shared IR builds functions that return, or call a function returning, a struct wider than eight
  words, and x86_64 selects them with its legacy hidden result pointer convention for a struct of eight
  words or more, so IR-built and legacy functions call each other either way (#1813). aarch64, riscv64
  and wasm keep such functions on their legacy emitters. A field read straight off such a call
  (`return f().x`, `if f().x == k`) now answers right in a function built from the shared IR. A
  function still emitted through the legacy path reads it as 0 (#2030). PATCH.
- An enum counts its layout size, not 0 bytes, in a `when size(T)` guard and in a tuple's size and
  component offsets (Types §6.1, §6.2). `pick(E, 42)` under `when size(T) >= 1` used to be refused at
  check time and now runs. `size((E, u8))` was 8 and is now 16, so it is no longer smaller than
  `size(E) + size(u8)`. The layout size of an enum without `@repr` is still a whole-word tag plus
  payload where Types §6.2 gives the smallest fitting `uN` (#2033). The same fix lets
  `standard_type_byte_size` and `layout_type_size_bytes` answer an enum's size in a seed-built
  compiler: the frozen seed emitted `return enum_layout(...).size` as 0, so a struct with an enum field
  read as not word-granular and the IR builder declined it. The seed-forms row is
  `call_sret_field_return` (#2030). PATCH.
