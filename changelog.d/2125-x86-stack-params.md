- x86_64 selects a function with more than six parameters from the shared IR, reading the seventh and
  later from the caller's stack in the SysV layout the legacy emitter uses, so a legacy caller reaches
  an IR-built callee of any arity (#2125, slice 1). A call with more than six arguments, and a function
  that returns through the hidden result pointer with a parameter past the fifth, stay on the legacy
  emitter. PATCH.
