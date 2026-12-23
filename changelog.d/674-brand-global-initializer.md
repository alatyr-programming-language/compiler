- On x86_64 a module global initialized by brand constructors, `mut G : Id = Id(5)` or
  `G : [2]Id = [Id(1), Id(2)]`, now holds the values it is given; it read back as zero before (#674, #1960;
  Types §4.4). PATCH.
