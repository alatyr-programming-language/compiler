- **`scripts/metrics.sh` reads #2070 criterion 1 against abandoned cancels only (#2119).** A new row,
  `cancelled for criterion 1`, gives the window's hand-cancelled or renamed-away gate runs over all its
  runs, e.g. `13/111 = 11.7% (abandoned/other only; 9 superseded-by-same-branch excluded as queue
  recomposition)`, and whether that is within the 10 % cap. A run cancelled because a later run of the
  same branch replaced it is the landing queue recomposing a stack, not a wasted gate; it stays in the
  `gate verdicts` breakdown but no longer counts against the cap.
