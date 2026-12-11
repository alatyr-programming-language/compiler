- A store evaluates its place first (OP-13, spec 1.15.0, Memory §1.6): `deref(p()) = q()` runs `p()`
  before `q()`, and `xs[10].f = f()` traps before `f()` runs, wherever the shared IR builds the
  function. The IR now builds `deref(e) = v` through any pointer operand whose declaration spells its
  pointee (a call, a field, a `bitcast`), into a one-word scalar or a pointer-reachable struct or enum,
  and `G[i] = v` into a module-global word array (OP-10's order). PATCH.
