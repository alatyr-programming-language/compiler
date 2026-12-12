- The merge queue lands the deepest green stack of a round as soon as it is green, without waiting for
  the shallower stacks it contains; a red or reseed-owed stack below it still stops the landing there,
  and the shallower runs are left to finish rather than cancelled (#2093).
