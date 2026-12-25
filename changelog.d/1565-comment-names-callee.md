- **Codegen: a comment that names a function no longer changes its code** (#1565). The scan that finds the
  callers of a fixed-array parameter function counted words in comments, so mentioning the function there
  held it to the legacy emitter, where a parameter shadowing a module constant answered the constant.
