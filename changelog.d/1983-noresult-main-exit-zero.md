- A `main` that declares no result now exits with status 0 on every backend, as ABI appendix §3.3
  requires. The default entry wrapper passed the result register to the exit call whatever `main`
  declared, so `main := fn() { x : u64 = 42 }` exited 42. PATCH.
