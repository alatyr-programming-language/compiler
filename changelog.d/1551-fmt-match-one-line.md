- **`fmt` lays out `match` by TOOL-23 (Tooling §4.3.3, spec 1.15.0; #1551).** A one-line-eligible
  `match`, one whose every arm body is one expression (bare or braced) and which holds no `comptime for`
  arm template, is written `match x { p1 => e1; p2 => e2 }` when it fits in 100 columns, in any
  position. Otherwise it is wrapped one arm per line. `fmt` used to separate arms with `,`, a Parse
  error under SYN-8, both on one line and wrapped. It now writes `; ` on one line and nothing between
  wrapped arms. An arm body keeps the form it was written in: `=> { v }` keeps its braces, which `fmt`
  used to drop, and a braced body in a wrapped `match` becomes a three-line block.
