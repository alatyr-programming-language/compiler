- **An enum whose payload is an instance of a generic enum is counted with its type arguments** (#2229,
  Overview §6). `D := enum { Z, Y(Result(u64, E)) }` was sized as if `E` were one word, so a returned
  `D.Y(…)` lost the innermost payload and the program read 0 in its place.
