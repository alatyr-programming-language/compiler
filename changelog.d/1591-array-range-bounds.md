- A range of a fixed array, `xs[lo..hi]`, traps when it is not inside the array, whether the bounds are
  literals or computed. It built a view past the array's end. Ranges of an array field and of a module
  array of one-word elements are built too. For a module array of other elements only the range's length is
  right, as before: reading an element stops the program (#1591).
