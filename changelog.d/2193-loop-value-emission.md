- **What a program uses only in a `break` value, in the body of a value loop, or in the place of a field
  store is emitted** (#2193, #2049). A function, a generic instance or a literal used only there failed the
  build at the linker with no location, and a call in a value loop's body lost its defaulted argument. A
  `break` value that is a string literal, or a call returning a struct, enum or `str` of more than one word,
  is refused with its source line on x86_64 until a value loop carries it whole (#2245).
