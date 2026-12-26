- The compiler reads a token's kind without copying the token, and compares a word only with the keywords of
  its length, so a small program compiles in about a fifth less time (#2070).
- Types are recorded only for the standard-library declarations a program can reach by name, each module is
  lexed once, and the first parsing pass no longer reads the library's function bodies. Together with the two
  changes above, a small program compiles in about half the time (#2070).
