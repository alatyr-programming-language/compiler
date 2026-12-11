- A call that elides a concrete allocator parameter `ptr(mut X)` inside `alloc::with(m)`, where `m`
  is of another type (an `std::os::OsArena` for a `ptr(mut Arena)` parameter), is now refused at the
  call with a located diagnostic naming both types (Functions §5.5, MEM-15). It used to pass check and
  run with the wrong allocator. Pass the allocator explicitly. PATCH.
