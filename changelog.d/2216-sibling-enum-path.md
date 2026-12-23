- **An enum named through a sibling module keeps its payload (#2216).** Inside a nested module, `kinds::Er`
  means the nearest enclosing module's `kinds` (Modules §3); its payload was sized as no words and lost.
