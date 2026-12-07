- A local of one primitive type passed as the place for an `out` / `in out` parameter of another
  (`mut lo : u32` into `in out x : u64`) is now a located `type mismatch` at the argument (Functions
  §2.3). It used to compile, and the callee stored the parameter width through the narrower place:
  a neighbouring local was overwritten. PATCH.
