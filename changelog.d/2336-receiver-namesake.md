- **A method call links when another module has a generic function of the same name** (#2336, Functions
  §1.4). `v := vec::new(u64, a)` and then `v.free()`, in a program that also uses `alloc::deque` or names
  `base::alloc`, failed at the linker with an undefined reference to `alloc__vec__free__u64`.
  A name bound in scope (declared there, imported, or written with its module) is now the function a call with
  its type arguments left out runs, when it takes that many arguments. Before, x86_64 called the function of
  that name in the module of the first argument's type. If the function takes another type, the call is refused
  with its source line. A receiver that a generic call returned may still fail to link in such a call (#2380).
