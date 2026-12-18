- A `for` range `lo..hi` whose two bounds have no common type is now refused with a located
  signed/unsigned diagnostic (Control Flow §6, CF-13): the range operator's two operands, one signed
  and one unsigned, have no implicit conversion between them (only widening is implicit, Types §4.3).
  A literal bound still takes the other's type, two literal bounds still take the native signed default,
  and two bounds of one signedness that differ only in width keep their common wider type. PATCH.
