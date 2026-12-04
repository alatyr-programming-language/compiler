- A function holding an identity-class `bitcast` (a word-scalar or `ptr(<scalar>)` target, such as
  `unchecked bitcast(usize, p)`) is now built by the shared IR when a program is compiled, as
  `alatyr ir` already built it (#1781; Types §4.4, Memory §4.5). Each emit entry rewrites such a node
  into its operand for the legacy lowerers, and the builder met the operand under the bitcast's type and
  refused the function, so every backend emitted it through its legacy path. The builder now reads the
  nodes as written.
