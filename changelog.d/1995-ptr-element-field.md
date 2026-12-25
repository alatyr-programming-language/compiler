- **Codegen: `ptr(xs[i])`, `ptr(s.f)` and `ptr` of an array parameter are built by the shared IR** (#1995), with
  the index checked as the read's is. A narrow field's address, and a
  `ptr(mut …)` of a narrow element (#549), still go to the legacy emitter.
