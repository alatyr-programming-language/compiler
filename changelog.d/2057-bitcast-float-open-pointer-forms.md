- A `bitcast` between `f32` / `f64` and an `Option(ptr(T))` or a code pointer `fn(…)` is now refused with
  a located diagnostic, in either direction (Types §4.4, TYP-20). Whether these count as pointer types is
  undecided (spec#266), so the refusal says that. No program with a specified meaning is refused. PATCH.
