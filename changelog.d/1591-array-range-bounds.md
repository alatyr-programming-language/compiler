- A range of a fixed array, `xs[lo..hi]`, traps when it is not inside the array, whether the bounds are
  literals or computed. It built a view past the array's end. Ranges of an array field and of a module
  array of one-word elements are built too. A range of a module array of other elements is refused: only its
  length was right, reading an element crashed (#1591).
