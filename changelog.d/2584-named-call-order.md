- **A named call evaluates its arguments in the order written (#2584).** `sub(b = f(), a = g())` ran `g` before
  `f`, because the arguments were put in parameter order first; Functions §5.4 orders them as written. Where the
  two orders can be told apart, the call goes through a function the compiler makes, whose parameters stand in the
  written order; every other named call compiles as before. Refused with the callee's line: a call that leaves a
  parameter to a default which would run before a written argument, unless their order cannot be seen (which runs
  first is open in the specification, spec #290): beside a default that is a call, an argument may not be a call, may
  not run a conversion or an operator the program defines, may not trap (`n + 1`, `t[k]`, `u8(n)`) and may not read
  what the default could change; one with effects out of order to a variadic
  callee, to a callee with a type parameter of its own name, or where two overloads take the same names; and named
  arguments in a call of a local function value that hides a function of its name.
- **A named call, a call that omits its allocator and a call that is passed a capturing closure mean the function
  their name is bound to in the calling module (#2584).** Each took the last function of that name in the program,
  so another module's defaults, parameter order or body could get into the call without a diagnostic.
- **A named call may be written over several lines, with comments and with any string in an argument (#2584).** The
  argument names were found by a scan of the text, which refused the first two and could crash the compiler.
- **A named call is a call wherever it stands in a function (#2584).** Inside an array, tuple or enum literal,
  `two(b = 1, a = 2)` could compile to a wrong value; in an assignment to a field or an element, an index, a `break` or
  a default it was refused.
