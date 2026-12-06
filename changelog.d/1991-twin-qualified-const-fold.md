- A module-level `const` read on aarch64, riscv64 and wasm now resolves in the module whose text
  spells it, so `X : u64 = m::X + 1` answers 2 where it answered 1. The three twins named a
  module-level global by its bare source identifier and addressed that label for every read, so two
  modules that each declare `X` shared one address and the read reached whichever cell survived. The
  value is now folded into the use, as x86_64 has always folded it. The fold fires only where two
  modules spell the same name: a `mut` global, a float, and every uniquely-named const keep the cell
  they address today. PATCH.
