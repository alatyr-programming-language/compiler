- **What a program uses only in a `break` value, in the body of a value loop, or in the place of a field
  store is emitted** (#2193, #2049). A function, a generic instance or a literal used only there failed the
  build at the linker with no location, and a call in a value loop's body lost its defaulted argument. On
  x86_64 a `break` value that is not one word is refused with its source line, by its type whatever its
  shape, until a value loop carries it whole (#2245). A local declared in a value loop's body has its own
  frame slot; one in a loop inside a larger expression is refused (#2246). Most such programs failed at the
  linker or answered a wrong value.
