- **A method call on a local that a generic call returned links when another module has a generic function
  of the same name** and both functions return the same builtin scalar (#2336, Functions §1.4).
  `v := vec::new(u64, a)` and then `v.free()`, in a program that also uses `alloc::deque` or names
  `base::alloc`, failed at the linker with an undefined reference to `alloc__vec__free__u64`. Still failing:
  two functions with any other result, such as `v.clear()` on a `Vec` in a program that also uses
  `alloc::hashmap` (#2421), and a name the program itself declares or imports (#2413).
