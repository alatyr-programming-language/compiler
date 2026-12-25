- **A method call on a local that a generic call returned links when another module has a generic function
  of the same name** (#2336, Functions §1.4). `v := vec::new(u64, a)` and then `v.free()`, in a program that
  also uses `alloc::deque` or names `base::alloc`, failed at the linker with an undefined reference to
  `alloc__vec__free__u64`. It may still fail when the program itself declares or imports that name (#2413).
