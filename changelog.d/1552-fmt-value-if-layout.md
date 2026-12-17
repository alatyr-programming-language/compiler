- **`fmt` lays out a value-`if` by TOOL-24 (Tooling §4.3.3, spec 1.15.0; #1552).** A value-`if` whose
  every branch holds one expression, through each `else if` link, is written on one line when it fits
  in 100 columns. Otherwise it takes the statement-`if` shape: each branch on its own lines, `} else {`
  and `} else if c {` on the closing line, the chain flat. `fmt` used to keep an overflowing value-`if`
  on its line and break it inside a branch's operator chain, or always break its condition when it
  wrapped. The condition is now broken after each operator only when the `if` line still overflows,
  because the outermost construct wraps first.
