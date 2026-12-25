- **On x86_64 a `comptime for` over a type's members reads its variable right** (#1994, #2371, #2373,
  Comptime §8.3). In nested loops the outer variable was read as the inner one, and `f.name` outside
  `display` was an empty `str` or did not link. `comptime if` may now ask `typeinfo(f.type)`. This holds for
  the functions the shared IR builds.
