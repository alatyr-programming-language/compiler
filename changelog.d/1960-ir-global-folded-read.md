- The shared IR now reads a `mut` module global of a niche-folded type, `mut G : Option(ptr(T)) =
  Option.None`, whole: a fresh one-word object copied from the global's address, in every position an
  aggregate takes (a return, a `match` scrutinee, an initializer, an argument) (#1960; Types §6.2).
  x86_64 selects such a reader from the IR at the label its data emitter already gives the global, one
  word, and its legacy emitter, its data cell and the IR now ask one predicate,
  `lower_layout::global_has_folded_ptr_cell`. aarch64, riscv64 and wasm still lay the global out as a
  two-word tagged pair, and the twins drop a store to it (#1961), so their selectors keep refusing it and
  those readers stay on their legacy paths. A store to such a global is not built by the IR yet.
