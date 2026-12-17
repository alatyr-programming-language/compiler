- A `bitcast` between a plain `ptr(…)` and `f32` / `f64`, in either direction, is now refused with a
  located diagnostic (Types §4.4, TYP-20), inside `unchecked` too; the crossing is written in two steps
  through `usize`. Whether `Option(ptr(T))`, a code pointer and a brand over a pointer count as pointer
  types here is open (spec#266), so those forms are left as the pinned spec says, not refused. PATCH.
