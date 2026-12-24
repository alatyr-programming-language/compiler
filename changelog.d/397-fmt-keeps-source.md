- **`alatyr fmt` keeps every comment** (#397, Tooling §4.3.4): a comment inside a body stays above the line it
  documents, or one space after it. A trailing comment stays on the first line of a construct that is laid
  out on several (#1554, TOOL-26).
- **`alatyr fmt` no longer writes a different program** (#1395, #654, #2142, Tooling §4.3): each formatted
  declaration is compared with its source. One that `fmt` cannot rebuild, such as a `module` line or some
  `comptime match` arms, is left as written and reported on standard error. An OR-pattern of a statement
  `match`, a `return` without a value, `~x` and the operand of `unchecked` keep the form they were written in.
- **A list or operator chain with an element laid out on several lines is wrapped** (#1553, TOOL-25), one
  element per line, and so is the list around it.
