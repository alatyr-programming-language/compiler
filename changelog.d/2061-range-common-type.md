- A range iterated by `for` or `comptime for` now yields the common type of its two bounds in full
  (Control Flow §6, CF-13). Refused with a located diagnostic: a brand bound beside a plain integer or
  another brand; a constant bound whose value the other bound's type cannot hold (`-1..n` with
  `n : usize`); and, in `comptime for`, a signed bound beside an unsigned one. Of two bounds of different
  width the element type is the wider one, whichever side it is on; `u8..u32` gave `u8`, so arithmetic on
  the loop variable could trap. PATCH.
