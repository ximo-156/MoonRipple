///|
/// Look for the unqualified `test` keyword outside balanced groups in the
/// literal/comment-masked source. Unlike the lint declaration scanner, this
/// does not require the keyword to start a line (e.g. `fn f() {}; test {}`).
fn impact_mbt_has_inline_test(code : String) -> Bool {
  let chars = code.to_array()
  let groups : Array[Char] = []
  for i in 0..<chars.length() {
    match chars[i] {
      '(' => groups.push(')')
      '[' => groups.push(']')
      '{' => groups.push('}')
      ')' | ']' | '}' =>
        // Unbalanced input is not reliable evidence of a test-free package.
        if groups.pop() != Some(chars[i]) {
          return true
        }
      't' if groups.is_empty() =>
        if (
            i == 0 ||
            (
              !moonbit_is_ident_char(chars[i - 1]) &&
              chars[i - 1] != '@' &&
              chars[i - 1] != '/' &&
              chars[i - 1] != '.' &&
              chars[i - 1] != '#'
            )
          ) &&
          moonbit_match_word(chars, i, "test") {
          return true
        }
      _ => ()
    }
  }
  !groups.is_empty()
}

///|
/// Inspect the info string after a complete Markdown fence opener. This is
/// deliberately an inventory hint, not an attempt to compile the example.
fn impact_mbt_doctest_fence(line : StringView) -> Bool {
  if !line.has_prefix("```") && !line.has_prefix("~~~") {
    return false
  }
  let chars = line.to_array()
  let mut i = 3
  while i < chars.length() && chars[i] == chars[0] {
    i += 1
  }
  let mut language = true
  while i < chars.length() {
    if moonbit_is_whitespace(chars[i]) {
      i += 1
      continue
    }
    let start = i
    while i < chars.length() && !moonbit_is_whitespace(chars[i]) {
      i += 1
    }
    let word = String::from_array(chars[start:i]).to_lower()
    if language {
      if word != "mbt" && word != "moonbit" {
        return false
      }
      language = false
    } else if word == "test" || word == "check" {
      return true
    }
  }
  false
}

///|
/// Inventory is conservative: executable documentation fences and ordinary
/// top-level test blocks count, independent of the source file's basename.
/// Unknown lexical input counts as a possible test rather than an empty package.
fn impact_mbt_source_contains_tests(path : String, source : String) -> Bool {
  let docs = if path.has_suffix(".mbt.md") {
    source
  } else if path.has_suffix(".mbt") {
    let view = moonbit_lex(source)
    if !view.issues.is_empty() || impact_mbt_has_inline_test(view.declarations) {
      return true
    }
    view.comments
  } else {
    return false
  }
  // Counting a displayed/unsupported fence conservatively only adds a package;
  // it cannot suppress real tests. Fence execution remains the runner's job.
  for line in docs.split("\n") {
    let text = moonbit_trim(line)
    let content = if text.has_prefix("///") {
      moonbit_trim(text[3:])
    } else {
      text
    }
    if impact_mbt_doctest_fence(content) {
      return true
    }
  }
  false
}
