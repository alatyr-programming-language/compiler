- **A qualified call reaches the member of an overload set its arguments select** (#455, #568, #1745, Modules
  §3, Functions §1.4). `base::num::wrapping_add(i32(40), i32(2))` and `base::str::next(it)` over a `SplitIter`
  passed `check` and then failed at link on x86_64, because only the set's first member was emitted.
- **A qualified call takes the default of an argument it omits** (#2399, Functions §5.1). `m::f(40)` over
  `f(p : u64, q : u64 = 2)` answered 40. A default that reads a name of its own module is refused with a located
  diagnostic in such a call.
- **An overloaded call selects by the type of the binding in scope** (#2364, Functions §1.4). On x86_64 a name that
  another block binds with another type could select that type's member.
