- **`alatyr fmt` keeps every comment** (#397, Tooling §4.3.4): a comment inside a body stays above the line it
  documents, or one space after it. A trailing comment stays on the first line of a construct that is laid
  out on several (#1554, TOOL-26), and on its own link of a member chain (TOOL-33). A second `fmt` changes
  nothing, also when the file has no final newline.
- **`alatyr fmt` writes an empty block as `{}`** (Tooling §4.3.2), no longer on two lines.
- **`alatyr fmt` no longer writes `mut`** before a binding below a name that ends in `mut` (`x := is_mut`).
- **`alatyr fmt` no longer writes a different program** (#1395, #654, #2142, Tooling §4.3): each formatted
  declaration is compared with its source. One that `fmt` cannot rebuild, such as a `module` line or some
  `comptime match` arms, is left as written and reported on standard error, and so is the rest of a file whose
  declarations it cannot tell apart. An OR-pattern of a statement `match`, a `return` without a value, `~x` and
  the operand of `unchecked` keep the form they were written in.
- **A list or operator chain with an element laid out on several lines is wrapped** (#1553, TOOL-25), one
  element per line, and so is the list around it.
- **A `return`, `break` or `continue` that ends its line ends its statement** (Grammar §2.6): the next line is
  no longer read as its value or its label, which changed the program or refused it.
- **A bare `return` in a body with a result `-> T`, and a bare `break` out of a `loop` whose value is used, are
  refused with the line of the keyword** (Functions §3.4, Control Flow §7.2, §7.3), also when written `return;`
  or `break;`. Such a program built and answered a wrong value, or stopped with an internal error. Write the
  value on the line of the `return` or `break`.
