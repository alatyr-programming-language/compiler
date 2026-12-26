- **A `comptime for` range may take its bound from an outer `comptime for`** (#1994, Comptime §8.3, §9.1):
  `comptime for i in 1 .. 4 { comptime for j in 0 .. i { … } }`. It was refused on x86_64 and trapped on the
  other targets. This holds for the functions the shared IR builds.
