- `alatyr fmt` now breaks a member chain, a postfix expression with two or more `.` postfixes, before
  each `.` when it overflows 100 columns or holds an always multi-line receiver or link: the receiver
  stays on the opening line and each link starts its own continuation line one level in, `.` first
  (#1988; Tooling §4.3.3, TOOL-29). It used to keep such a chain on one line.
