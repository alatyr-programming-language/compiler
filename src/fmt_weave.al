## selfhost::fmt_weave — the part of `alatyr fmt` that answers for the SOURCE TEXT of a declaration.
##
## `fmt.al` renders a declaration from the AST, and the AST keeps neither comments nor every spelling.
## This module compares the render with the source it stands for, token by token, and does one of two
## things with the declaration (Tooling §4.3: `fmt` is semantics-preserving and comment-preserving):
##
##   * every code token of the source is in the render, in order: the comments the render lacks are put
##     back where Tooling §4.3.4 places them (`weave`);
##   * otherwise the render says something the source does not, or a comment has no line to stand on:
##     the declaration is written as the author wrote it (`finish`). A formatter that leaves a
##     declaration alone is incomplete; one that drops an arm of a `match` rewrites the program (#1395).
##
## The regions `begin` cuts tile the file, so whatever the parser keeps no declaration for (a `module`
## line) lies in some region, fails that region's comparison, and is written out with it.
##
## While a declaration is being rendered, `fmt.al` also asks here what the comments say about the
## construct it has just laid out on one line (`hint`): a comment inside it makes one line impossible,
## and a comment trailing it suppresses its re-wrapping.
(push_str, push_byte, push_int) := rt
WordKind := lexrt::WordKind

## The word table of the region being formatted. Entry `e` has six words: the start and end of code
## token `e`, whether the render leaves token `e` out by rule, the render offset of token `e` plus one
## (0: not matched), and the start and end of comment `e`.
mut TAB : usize = 0
mut TAB_CAP : usize = 0
mut NTOK : usize = 0
mut NCOM : usize = 0
## Where the region's render begins in the output buffer, and the point (source token, render offset)
## up to which the two are known to agree.
mut OUT0 : usize = 0
mut CK_I : usize = 0
mut CK_O : usize = 0

tab_get := fn(e : usize, f : usize) -> usize { rt::wtab_get(rt::WTab(TAB), rt::wtab_at(e, 6, f)) }
tab_set := fn(e : usize, f : usize, x : usize) { rt::wtab_set(rt::WTab(TAB), rt::wtab_at(e, 6, f), x) }

byte_at := fn(p : ptr(u8), i : usize) -> u8 { bytes(str_at((p + i), 1))[0] }

## A byte of a name or number: a letter, a digit, `_`, or a byte of a multi-byte character.
is_word := fn(b : u8) -> bool {
  (b >= 97 and b <= 122) or (b >= 65 and b <= 90) or (b >= 48 and b <= 57) or b == 95 or b >= 128
}

## The first `\n` in `[from, end)`, or `end`.
line_end := fn(p : ptr(u8), from : usize, end : usize) -> usize {
  mut i := from
  while i < end {
    if byte_at(p, i) == 10 { return i }
    i += 1
  }
  end
}

has_newline := fn(p : ptr(u8), from : usize, end : usize) -> bool { line_end(p, from, end) < end }

## The start of the line that holds offset `at`.
line_start := fn(p : ptr(u8), at : usize) -> usize {
  mut i := at
  while i > 0 {
    if byte_at(p, i - 1) == 10 { return i }
    i -= 1
  }
  0
}

## The first byte in `[from, end)` that is not blank, or `end`.
skip_blank := fn(p : ptr(u8), from : usize, end : usize) -> usize {
  mut i := from
  while i < end {
    if not lexrt::is_space(byte_at(p, i)) { return i }
    i += 1
  }
  end
}

## The first code token at or after `from`, or `end`: blanks and comments are passed over.
tok_start := fn(p : ptr(u8), from : usize, end : usize) -> usize {
  mut i := skip_blank(p, from, end)
  while i < end {
    if byte_at(p, i) != 35 { return i }                                  ## '#'
    i = skip_blank(p, line_end(p, i, end), end)
  }
  end
}

## The end of a quoted literal whose opening quote is at `s`; a `\` escapes the byte after it.
quote_end := fn(p : ptr(u8), s : usize, end : usize) -> usize {
  q := byte_at(p, s)
  mut i := s + 1
  while i < end {
    b := byte_at(p, i)
    if b == q { return i + 1 }
    if b == 92 { i += 1 }
    i += 1
  }
  end
}

## The end of the code token at `s`: a word, a quoted literal, or one byte of punctuation.
tok_end := fn(p : ptr(u8), s : usize, end : usize) -> usize {
  b := byte_at(p, s)
  if b == 34 or b == 39 { return quote_end(p, s, end) }                  ## '"', '\''
  mut i := s + 1
  if is_word(b) {
    while i < end {
      if not is_word(byte_at(p, i)) { return i }
      i += 1
    }
  }
  i
}

## The first comment in `[from, end)` with no code token before it, or `end`.
comment_start := fn(p : ptr(u8), from : usize, end : usize) -> usize {
  i := skip_blank(p, from, end)
  if i < end {
    if byte_at(p, i) == 35 { return i }
  }
  end
}

is_closer := fn(b : u8) -> bool { b == 41 or b == 93 or b == 125 }       ## ')', ']', '}'

## The first byte of source token `i`; 0 past the last one.
src_byte := fn(src : ptr(u8), i : usize) -> u8 {
  if i >= NTOK { return 0 }
  byte_at(src, tab_get(i, 0))
}

src_text := fn(src : ptr(u8), i : usize) -> str {
  if i >= NTOK { return "" }
  s := tab_get(i, 0)
  str_at((src + s), tab_get(i, 1) - s)
}

## Does a line break stand between source token `i` and the one before it?
src_breaks := fn(src : ptr(u8), i : usize) -> bool {
  if i == 0 or i >= NTOK { return true }
  has_newline(src, tab_get(i - 1, 1), tab_get(i, 0))
}

## The source token that closes the bracket opened by token `i`; `NTOK` when there is none. With
## `flat`, also `NTOK` when a `,` stands directly inside the bracket: `(a, b)` is a tuple, not a group.
src_partner := fn(src : ptr(u8), i : usize, flat : bool) -> usize {
  mut depth : usize = 0
  mut k := i
  while k < NTOK {
    b := src_byte(src, k)
    if b == 40 or b == 91 or b == 123 { depth += 1 }
    if is_closer(b) {
      depth -= 1
      if depth == 0 { return k }
    }
    if flat and b == 44 and depth == 1 { return NTOK }
    k += 1
  }
  NTOK
}

## Does a `(` after source token `i` open an argument list rather than group an expression?
is_callee := fn(src : ptr(u8), i : usize) -> bool {
  b := src_byte(src, i)
  if b == 41 or b == 93 { return true }
  if not is_word(b) { return false }
  match lexrt::word_kind(src_text(src, i)) {
    WordKind::Prefix => { false }
    WordKind::Contextual => { src_text(src, i) != "is" }
    WordKind::Keyword => { true }
    WordKind::Plain => { true }
  }
}

## The walk over the source tokens and the render: the next source token, the render offset reached,
## the source token at which the render passes `mark` (`NTOK` until then), and the last token matched.
Walk := struct { i : usize, o : usize, first : usize, last : usize }

## May the render leave out source token `c.i`, its own next token standing at `o`? A trailing `,`
## before a closing bracket; a `;` where the render breaks the line or closes the block; the parentheses
## of a group the render needs no parentheses for; the braces of `else { if … }`, written `else if`.
src_may_skip := fn(c : Walk, src : ptr(u8), out : ptr(u8), o : usize, oend : usize) -> bool {
  b := src_byte(src, c.i)
  if b == 44 { return is_closer(src_byte(src, c.i + 1)) }
  if b == 59 {
    if o >= oend or c.o == 0 { return true }
    return byte_at(out, o) == 125 or has_newline(out, c.o, o)
  }
  mut close := NTOK
  if b == 40 {
    if not src_breaks(src, c.i) {
      if is_callee(src, c.i - 1) { return false }
    }
    close = src_partner(src, c.i, true)
  }
  if b == 123 and c.i > 0 {
    if src_text(src, c.i - 1) == "else" and src_text(src, c.i + 1) == "if" { close = src_partner(src, c.i, false) }
  }
  if close >= NTOK { return false }
  tab_set(close, 2, 1)
  true
}

## May the render hold the token at `o` (ending at `oe`), which the source lacks? A `,` before a closing
## bracket, and the separator of two items the source separates by a line break: a `;`, or a `,` that
## ends its line. A `;` may also follow a `}`, which separates two items by itself.
out_may_skip := fn(c : Walk, src : ptr(u8), out : ptr(u8), o : usize, oend : usize) -> bool {
  b := byte_at(out, o)
  if b == 59 {
    if c.i > 0 {
      if src_byte(src, c.i - 1) == 125 { return true }
    }
    return src_breaks(src, c.i)
  }
  if b != 44 { return false }
  n := tok_start(out, o + 1, oend)
  if n >= oend { return true }
  if is_closer(byte_at(out, n)) { return true }
  src_breaks(src, c.i) and has_newline(out, o, n)
}

## Is the source `(` at `c.i` a group the render leaves out, though a `(` stands at `o` as well? Of
## `((a + b) % 8)`, written `(a + b) % 8`, the outer pair goes: what follows a kept pair is the same on
## both sides, and what follows the outer one is not what follows `(a + b)`.
src_drops_group := fn(c : Walk, src : ptr(u8), out : ptr(u8), o : usize, oend : usize) -> bool {
  if src_byte(src, c.i) != 40 or src_byte(src, c.i + 1) != 40 { return false }
  if not src_breaks(src, c.i) {
    if is_callee(src, c.i - 1) { return false }
  }
  close := src_partner(src, c.i, true)
  if close >= NTOK { return false }
  mut after := close + 1
  if src_byte(src, after) == 59 { after += 1 }
  n := tok_start(out, out_partner(out, o, oend), oend)
  if n >= oend { return false }
  src_text(src, after) != str_at((out + n), tok_end(out, n, oend) - n)
}

## The offset past the bracket that closes the one the render opens at `o`, or `oend`.
out_partner := fn(out : ptr(u8), o : usize, oend : usize) -> usize {
  mut depth : usize = 0
  mut k := o
  while k < oend {
    b := byte_at(out, k)
    e := tok_end(out, k, oend)
    if b == 40 or b == 91 or b == 123 { depth += 1 }
    if is_closer(b) {
      depth -= 1
      if depth == 0 { return e }
    }
    k = tok_start(out, e, oend)
  }
  oend
}

## Walk from `c` to the end `oend` of the render, recording where each source token stands in it. False
## at the first token one side has and the other must not lack.
walk := fn(in out c : Walk, src : ptr(u8), out : ptr(u8), oend : usize, mark : usize) -> bool {
  loop {
    while c.i < NTOK {
      if tab_get(c.i, 2) == 0 { break }
      tab_set(c.i, 3, 0)
      c.i += 1
    }
    o := tok_start(out, c.o, oend)
    if o >= oend { break }
    if o >= mark and c.first >= NTOK { c.first = c.i }
    oe := tok_end(out, o, oend)
    mut same := src_text(src, c.i) == str_at((out + o), oe - o)
    if same {
      if src_drops_group(c, src, out, o, oend) { same = false }
    }
    if same {
      tab_set(c.i, 3, o + 1)
      c.last = c.i
      c.i += 1
      c.o = oe
    } else if src_may_skip(c, src, out, o, oend) {
      tab_set(c.i, 3, 0)
      c.i += 1
    } else if out_may_skip(c, src, out, o, oend) {
      c.o = oe
    } else {
      return false
    }
  }
  true
}

## Is every source token left after `c` one the finished render may leave out?
walk_done := fn(in out c : Walk, src : ptr(u8), out : ptr(u8), oend : usize) -> bool {
  while c.i < NTOK {
    if tab_get(c.i, 2) == 0 {
      if not src_may_skip(c, src, out, oend, oend) { return false }
    }
    c.i += 1
  }
  true
}

## Cut the next region: `[lo, hi)` holds one declaration with the comments above it, and `hi` is where
## the next declaration starts. Records its tokens and comments, and returns the region's end — its last
## token, with the comment that trails it; what follows belongs to the next region. The region's render
## will start at `out0` in the output buffer.
pub begin := fn(src : ptr(u8), lo : usize, hi : usize, out0 : usize) -> usize {
  mut tb := rt::WTab(TAB)
  mut tc := rt::Words(TAB_CAP)
  rt::wtab_reserve(tb, tc, rt::Words(0), rt::wtab_words(hi - lo + 1, 6))
  TAB = usize(tb)
  TAB_CAP = usize(tc)
  NTOK = 0
  NCOM = 0
  OUT0 = out0
  CK_I = 0
  CK_O = 0
  mut end := lo
  mut coms : usize = 0
  mut i := skip_blank(src, lo, hi)
  while i < hi {
    if byte_at(src, i) == 35 {
      e := line_end(src, i, hi)
      tab_set(coms, 4, i)
      tab_set(coms, 5, trim_end(src, i, e))
      coms += 1
      if NTOK > 0 and not has_newline(src, end, i) {
        NCOM = coms
        end = e
      }
      i = e
    } else {
      end = tok_end(src, i, hi)
      tab_set(NTOK, 0, i)
      tab_set(NTOK, 1, end)
      tab_set(NTOK, 2, 0)
      tab_set(NTOK, 3, 0)
      NTOK = NTOK + 1
      NCOM = coms
      i = end
    }
    i = skip_blank(src, i, hi)
  }
  end
}

## `end` moved back over the blanks that end `[s, end)`: no line of the output ends in one (§4.3.1).
trim_end := fn(p : ptr(u8), s : usize, end : usize) -> usize {
  mut e := end
  while e > s {
    if not lexrt::is_space(byte_at(p, e - 1)) { return e }
    e -= 1
  }
  e
}

## What the comments say about the construct rendered on one line at `[mark, sb.len)`.
pub Hint := enum { Nothing, Inside, Trails }

## Where the render of the region starts in the output buffer `data`.
render_start := fn(data : ptr(u8)) -> ptr(u8) { data + OUT0 }

## A comment inside the construct, between its first and its last token, makes one line impossible
## (TOOL-33; a one-line-eligible construct, §4.3.3). A comment that trails the one source line holding
## the whole construct suppresses its re-wrapping (§4.3.4), if the comment will stand on the construct's
## output line. When that source line is laid out as several, the comment goes to the first of them
## (TOOL-26), and a construct on a later one is wrapped by width: the next pass reads it without a comment.
pub hint := fn(in out sb : rt::StrBuf, mark : usize, src : ptr(u8)) -> Hint {
  if NCOM == 0 { return Hint.Nothing }
  mut c := Walk(i = CK_I, o = CK_O, first = NTOK, last = 0)
  if not walk(c, src, render_start(sb.data), sb.len - OUT0, mark - OUT0) { return Hint.Nothing }
  if c.first >= NTOK { return Hint.Nothing }
  from := tab_get(c.first, 0)
  to := tab_get(c.last, 1)
  mut k : usize = 0
  while k < NCOM {
    cs := tab_get(k, 4)
    if cs > from {
      if cs < to { return Hint.Inside }
      if has_newline(src, from, cs) { return Hint.Nothing }
      if on_first_line(src, render_start(sb.data), c, mark - OUT0) { return Hint.Trails }
      return Hint.Nothing
    }
    k += 1
  }
  Hint.Nothing
}

## Does the construct that starts at the render offset `mark` stand on the output line of the first token
## of its source line? `c` is the finished walk over it.
on_first_line := fn(src : ptr(u8), out : ptr(u8), c : Walk, mark : usize) -> bool {
  at := rendered_at(src_line_first(src, c.first), c.last + 1)
  if at == 0 or at > mark { return true }
  not has_newline(out, at - 1, mark)
}

## The first source token of the line that holds token `i`.
src_line_first := fn(src : ptr(u8), i : usize) -> usize {
  mut f := i
  while not src_breaks(src, f) { f -= 1 }
  f
}

## The render has reached the start of a statement: later walks begin here.
pub checkpoint := fn(in out sb : rt::StrBuf, src : ptr(u8)) {
  if NCOM == 0 { return }
  mut c := Walk(i = CK_I, o = CK_O, first = NTOK, last = 0)
  if walk(c, src, render_start(sb.data), sb.len - OUT0, 0) {
    CK_I = c.i
    CK_O = c.o
  }
}

## The buffer was cut back to `mark`: a checkpoint past it says nothing about the text that follows.
pub rolled_back := fn(mark : usize) {
  if CK_O + OUT0 > mark {
    CK_I = 0
    CK_O = 0
  }
}

push_range := fn(in out sb : rt::StrBuf, p : ptr(u8), from : usize, to : usize) {
  if to > from { push_str(sb, str_at((p + from), to - from)) }
}

push_spaces := fn(in out sb : rt::StrBuf, n : usize) {
  mut i : usize = 0
  while i < n {
    push_byte(sb, 32)
    i += 1
  }
}

push_comment := fn(in out sb : rt::StrBuf, src : ptr(u8), k : usize) { push_range(sb, src, tab_get(k, 4), tab_get(k, 5)) }

## The indent of the line that holds offset `at`.
indent_at := fn(p : ptr(u8), at : usize) -> usize {
  ls := line_start(p, at)
  skip_blank(p, ls, at) - ls
}

## The weaving of the comments into the render: how far the render is copied, the end of the last
## comment the render itself holds, the line break the last trailing comment stands at plus one, and,
## while the comments of an empty block are being written, the indent of its `}` plus one.
Weft := struct { cut : usize, seen : usize, taken : usize, block : usize }

## End an empty block whose comments have been written: its `}` goes on its own line.
close_block := fn(in out w : Weft, in out sb : rt::StrBuf) {
  if w.block == 0 { return }
  push_str(sb, "\n")
  push_spaces(sb, w.block - 1)
  w.block = 0
}

## Write comment `k` into the empty block `{}` whose `}` is at `no`: on its own line one level in, or,
## when it trails the `{`, on the line of the `{`. False when `no` closes no empty block.
weave_block := fn(in out w : Weft, in out sb : rt::StrBuf, src : ptr(u8), out : ptr(u8), k : usize, no : usize) -> bool {
  own := src_own_line(src, k)
  if w.block == 0 {
    if no == 0 or byte_at(out, no) != 125 { return false }
    open := trim_end(out, 0, no)
    if open == 0 or open <= w.cut { return false }
    if byte_at(out, open - 1) != 123 { return false }
    push_range(sb, out, w.cut, open)
    w.cut = no
    w.block = indent_at(out, open - 1) + 1
  } else if not own or w.cut != no {
    return false
  }
  if own {
    push_str(sb, "\n")
    push_spaces(sb, w.block + 1)
  } else {
    push_str(sb, " ")
  }
  push_comment(sb, src, k)
  true
}

## The first source token after comment `k`.
tok_after := fn(k : usize) -> usize {
  cs := tab_get(k, 4)
  mut lo : usize = 0
  mut hi := NTOK
  while lo < hi {
    mid := (lo + hi) / 2
    if tab_get(mid, 0) > cs { hi = mid } else { lo = mid + 1 }
  }
  lo
}

## Does comment `k` stand on a line of its own?
src_own_line := fn(src : ptr(u8), k : usize) -> bool {
  t := tok_after(k)
  if t == 0 { return true }
  has_newline(src, tab_get(t - 1, 1), tab_get(k, 4))
}

## The render offset of the first token in `[from, to)` the render holds, plus one; 0 when none.
rendered_at := fn(from : usize, to : usize) -> usize {
  mut i := from
  while i < to {
    if tab_get(i, 3) != 0 { return tab_get(i, 3) }
    i += 1
  }
  0
}

## Put comment `k` in its place (Tooling §4.3.4). A comment on its own line goes above the output line
## that begins with the token after it, at that line's indent, or one level deeper above a closing
## bracket. A trailing comment ends the output line that holds the first token of its source line
## (TOOL-26). False when there is no such line.
weave_comment := fn(in out w : Weft, in out sb : rt::StrBuf, src : ptr(u8), out : ptr(u8), oend : usize, k : usize) -> bool {
  t := tok_after(k)
  mut no := oend
  at := rendered_at(t, NTOK)
  if at != 0 { no = at - 1 }
  ## A stretch the renderer copies from the source brings its comments with it.
  oc := comment_start(out, max_of(w.seen, prev_end(out, no, oend)), oend)
  if oc < no {
    oe := line_end(out, oc, oend)
    if str_at((out + oc), trim_end(out, oc, oe) - oc) == str_at((src + tab_get(k, 4)), tab_get(k, 5) - tab_get(k, 4)) {
      w.seen = oe
      return true
    }
  }
  if src_own_line(src, k) {
    if no >= oend { return false }
    ls := line_start(out, no)
    if ls < w.cut or skip_blank(out, ls, no) != no { return weave_block(w, sb, src, out, k, no) }
    close_block(w, sb)
    push_range(sb, out, w.cut, ls)
    w.cut = ls
    mut ind := no - ls
    if is_closer(byte_at(out, no)) { ind += 2 }
    push_spaces(sb, ind)
    push_comment(sb, src, k)
    push_str(sb, "\n")
    return true
  }
  first := rendered_at(src_line_first(src, t - 1), t)
  if first == 0 { return false }
  le := line_end(out, first - 1, oend)
  if no < le { return weave_block(w, sb, src, out, k, no) }
  if le < w.cut or le + 1 == w.taken { return false }
  if line_has_comment(out, first - 1, le) or opens_after(src, le, t) { return false }
  close_block(w, sb)
  push_range(sb, out, w.cut, le)
  w.cut = le
  w.taken = le + 1
  push_str(sb, " ")
  push_comment(sb, src, k)
  true
}

## Does source token `t` stand inside a bracket opened after the render offset `le`? A comment moved up
## to the line that ends at `le` would leave that construct, whose layout then no longer answers for it:
## the second pass would join what the first one broke.
opens_after := fn(src : ptr(u8), le : usize, t : usize) -> bool {
  mut depth : usize = 0
  mut i := t
  while i > 0 {
    i -= 1
    at := tab_get(i, 3)
    if at != 0 and at <= le { return false }
    b := src_byte(src, i)
    if is_closer(b) { depth += 1 }
    if b == 40 or b == 91 or b == 123 {
      if depth == 0 { return true }
      depth -= 1
    }
  }
  false
}

max_of := fn(a : usize, b : usize) -> usize {
  if a > b { return a }
  b
}

## The end of the last render token before `no`, looking only as far back as the comments between them.
prev_end := fn(out : ptr(u8), no : usize, oend : usize) -> usize {
  mut e := no
  if no >= oend { e = oend }
  loop {
    e = trim_end(out, 0, e)
    ls := line_start(out, e)
    c := line_comment(out, ls, e)
    if c >= e { return e }
    e = c
  }
  e
}

## The comment on the line `[ls, le)`, or `le`: a `#` inside a literal starts none.
line_comment := fn(out : ptr(u8), ls : usize, le : usize) -> usize {
  mut i := skip_blank(out, ls, le)
  while i < le {
    if byte_at(out, i) == 35 { return i }
    i = skip_blank(out, tok_end(out, i, le), le)
  }
  le
}

line_has_comment := fn(out : ptr(u8), at : usize, le : usize) -> bool { line_comment(out, line_start(out, at), le) < le }

## Does the render `[from, oend)` hold a comment? Asked once every source comment has its place, from
## the end of the last one the render brought along: any other was put there twice.
comment_left := fn(out : ptr(u8), from : usize, oend : usize) -> bool {
  mut i := skip_blank(out, from, oend)
  while i < oend {
    if byte_at(out, i) == 35 { return true }
    i = skip_blank(out, tok_end(out, i, oend), oend)
  }
  false
}

## Write the render `out[0, oend)` to `sb` with every comment of the region in its place.
weave := fn(in out sb : rt::StrBuf, src : ptr(u8), out : ptr(u8), oend : usize) -> bool {
  mut w := Weft(cut = 0, seen = 0, taken = 0, block = 0)
  mut k : usize = 0
  while k < NCOM {
    if not weave_comment(w, sb, src, out, oend, k) { return false }
    k += 1
  }
  if comment_left(out, w.seen, oend) { return false }
  close_block(w, sb)
  push_range(sb, out, w.cut, oend)
  true
}

## The region's render stands at `[OUT0, sb.len)`: give it its comments, or replace it by the source text.
pub finish := fn(in out sb : rt::StrBuf, src : ptr(u8), lo : usize, end : usize) {
  out := render_start(sb.data)
  oend := sb.len - OUT0
  mut c := Walk(i = 0, o = 0, first = 0, last = 0)
  mut i : usize = 0
  while i < NTOK {
    tab_set(i, 2, 0)
    tab_set(i, 3, 0)
    i += 1
  }
  same := walk(c, src, out, oend, 0) and walk_done(c, src, out, oend)
  mut stop := c.i
  if stop >= NTOK { stop = NTOK - 1 }
  if same {
    stop = NTOK
    if NCOM == 0 and not comment_left(out, 0, oend) { return }
    ## The woven text is built after the render and then moved over it. An append writes a whole word, so
    ## the two stay eight bytes apart.
    push_spaces(sb, 8)
    woven := sb.len
    if weave(sb, src, out, oend) {
      n := sb.len - woven
      sb.len = OUT0
      push_range(sb, out, oend + 8, oend + 8 + n)
      return
    }
  }
  sb.len = OUT0
  verbatim(sb, src, lo, end)
  kept_note(src, stop)
}

## Say on standard error that a declaration was kept as written, and why: its layout is the author's, not
## the canonical one. `at` is the first source token the render does not follow; `NTOK` when the text was
## rebuilt and a comment found no place in it.
kept_note := fn(src : ptr(u8), at : usize) {
  if NTOK == 0 { return }
  mut ar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(ar, 4096)
  mut b := rt::strbuf(ar, 256)
  push_str(b, "alatyr: fmt: the declaration at line ")
  push_int(b, i64(line_no(src, tab_get(0, 0))))
  if at < NTOK {
    push_str(b, " is kept as written: fmt cannot rebuild its text at line ")
    push_int(b, i64(line_no(src, tab_get(at, 0))))
    push_str(b, "\n")
  } else {
    push_str(b, " is kept as written: a comment in it has no place in the formatted text\n")
  }
  rt::sb_flush(b, 2)
}

## The number, from 1, of the line that holds offset `at`.
line_no := fn(p : ptr(u8), at : usize) -> usize {
  mut line : usize = 1
  mut i : usize = 0
  while i < at {
    if byte_at(p, i) == 10 { line += 1 }
    i += 1
  }
  line
}

## Write the source text `[lo, end)` as the author wrote it, from its first line that is not blank.
pub verbatim := fn(in out sb : rt::StrBuf, src : ptr(u8), lo : usize, end : usize) {
  from := skip_blank(src, lo, end)
  to := trim_end(src, from, end)
  if from >= to { return }
  push_range(sb, src, from, to)
  push_str(sb, "\n")
}

## Write the comments of `[lo, end)`, a stretch with no code in it, one per line.
pub comments_only := fn(in out sb : rt::StrBuf, src : ptr(u8), lo : usize, end : usize) {
  mut i := comment_start(src, lo, end)
  while i < end {
    e := line_end(src, i, end)
    push_range(sb, src, i, trim_end(src, i, e))
    push_str(sb, "\n")
    i = comment_start(src, e, end)
  }
}
