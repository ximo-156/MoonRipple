///|
/// Shared MoonBit lexical views. Literal text is never code; interpolation
/// expressions are code for call checks but remain blank in declaration depth.
priv struct MoonbitLexView {
  declarations : String
  code : String
  comments : String
  literal_mask : Array[Bool]
  ends_in_raw : Bool
  issues : Array[(Int32, String)]
}

///|
priv enum MoonbitLexState {
  MLCode
  MLQuote(Char, Bool)
  MLRaw(Bool)
  MLInterpolation(Int32)
}

///|
fn moonbit_lex(src : String) -> MoonbitLexView {
  let chars = src.to_array()
  let blank = c => if c == '\n' || c == '\r' { c } else { ' ' }
  let declarations = chars.map(blank)
  let code = chars.map(blank)
  let comments = chars.map(blank)
  let literal_mask = Array::make(chars.length(), false)
  let issues : Array[(Int32, String)] = []
  let stack : Array[MoonbitLexState] = [MLCode]
  let mut i = 0
  let mut line = 1
  while i < chars.length() {
    let c = chars[i]
    if i == 0 && c == '\u{FEFF}' {
      i += 1
      continue
    }
    let state = stack[stack.length() - 1]
    if c == '\n' {
      match state {
        MLRaw(_) => ignore(stack.pop())
        MLQuote(_, _) | MLInterpolation(_) => {
          issues.push(
            (line, "unterminated string or interpolation at line end"),
          )
          while stack.length() > 1 {
            ignore(stack.pop())
          }
        }
        MLCode => ()
      }
      line += 1
      i += 1
      continue
    }
    match state {
      MLRaw(interpolate) => {
        literal_mask[i] = true
        if interpolate && c == '\\' && i + 1 < chars.length() {
          literal_mask[i + 1] = true
          if chars[i + 1] == '{' {
            stack.push(MLInterpolation(0))
            i += 2
            continue
          }
          // Escaped characters in $| remain literal, including an escaped slash.
          if chars[i + 1] != '\n' {
            i += 2
            continue
          }
        }
        i += 1
        continue
      }
      MLQuote(quote, interpolate) => {
        literal_mask[i] = true
        if c == '\\' && i + 1 < chars.length() {
          literal_mask[i + 1] = true
          if interpolate && chars[i + 1] == '{' {
            stack.push(MLInterpolation(0))
            i += 2
            continue
          }
          if chars[i + 1] != '\n' {
            i += 2
            continue
          }
        }
        if c == quote {
          ignore(stack.pop())
        }
        i += 1
        continue
      }
      MLCode | MLInterpolation(_) => ()
    }
    let in_literal = stack.length() > 1
    literal_mask[i] = in_literal
    // Raw line literals can start after code (e.g. `let s = #|text`).
    // Keep their braces and test-like words out of the declaration view.
    if !in_literal &&
      (c == '#' || c == '$') &&
      i + 1 < chars.length() &&
      chars[i + 1] == '|' {
      literal_mask[i] = true
      literal_mask[i + 1] = true
      stack.push(MLRaw(c == '$'))
      i += 2
      continue
    }
    if c == '/' && i + 1 < chars.length() && chars[i + 1] == '/' {
      while i < chars.length() && chars[i] != '\n' {
        comments[i] = chars[i]
        literal_mask[i] = in_literal
        i += 1
      }
      continue
    }
    if c == '/' && i + 1 < chars.length() && chars[i + 1] == '*' {
      let opened = line
      let mut depth = 1
      comments[i] = '/'
      comments[i + 1] = '*'
      literal_mask[i] = in_literal
      literal_mask[i + 1] = in_literal
      i += 2
      while i < chars.length() && depth > 0 {
        if i + 1 < chars.length() && chars[i] == '/' && chars[i + 1] == '*' {
          comments[i] = '/'
          comments[i + 1] = '*'
          literal_mask[i] = in_literal
          literal_mask[i + 1] = in_literal
          depth += 1
          i += 2
        } else if i + 1 < chars.length() &&
          chars[i] == '*' &&
          chars[i + 1] == '/' {
          comments[i] = '*'
          comments[i + 1] = '/'
          literal_mask[i] = in_literal
          literal_mask[i + 1] = in_literal
          depth -= 1
          i += 2
        } else {
          comments[i] = chars[i]
          literal_mask[i] = in_literal
          if chars[i] == '\n' {
            line += 1
          }
          i += 1
        }
      }
      if depth != 0 {
        issues.push((opened, "unterminated block comment"))
      }
      continue
    }
    if c == '"' || c == '\'' {
      literal_mask[i] = true
      // Both String and Bytes double-quoted literals support interpolation.
      // Nested quotes must stay in their own state so literal grouping cannot
      // leak into the declaration view and hide a later top-level test.
      stack.push(MLQuote(c, c == '"'))
      i += 1
      continue
    }
    match state {
      MLInterpolation(depth) => {
        if c == '}' && depth == 0 {
          ignore(stack.pop())
          i += 1
          continue
        }
        if c == '{' {
          stack[stack.length() - 1] = MLInterpolation(depth + 1)
        } else if c == '}' {
          stack[stack.length() - 1] = MLInterpolation(depth - 1)
        }
      }
      _ => ()
    }
    code[i] = c
    if !in_literal {
      declarations[i] = c
    }
    i += 1
  }
  let ends_in_raw = stack[stack.length() - 1] is MLRaw(_)
  if stack.length() > 1 && !ends_in_raw {
    issues.push((line, "unterminated string or interpolation at end of file"))
  }
  {
    declarations: String::from_array(declarations),
    code: String::from_array(code),
    comments: String::from_array(comments),
    literal_mask,
    ends_in_raw,
    issues,
  }
}

///|
fn moonbit_code_and_comments(view : MoonbitLexView) -> String {
  let code = view.code.to_array()
  let comments = view.comments.to_array()
  for i in 0..<code.length() {
    if comments[i] != ' ' {
      code[i] = comments[i]
    }
  }
  String::from_array(code)
}

///|
/// Reject incomplete lexical input instead of counting it as a clean scan.
/// This checks lexical coverage only, not MoonBit types or the full grammar.
pub fn validate_moonbit_source(source : String) -> Unit raise {
  validate_moonbit_view(moonbit_lex(source))
}

///|
/// Validation over an already-computed view, so a caller that needs the views
/// anyway (the scan engine, the declaration scanner) lexes the file once
/// instead of once per consumer.
fn validate_moonbit_view(view : MoonbitLexView) -> Unit raise {
  if !view.issues.is_empty() {
    let (line, message) = view.issues[0]
    raise Failure(
      "incomplete MoonBit lexical input at line \{line}: \{message}",
    )
  }
  moonbit_validate_public_coverage(view)
}

///|
/// Fix only whitespace outside MoonBit literal spans. Interpolation and raw
/// string bodies remain byte-for-byte unchanged; incomplete input is rejected.
/// A final newline is not inserted into a final raw-string content line.
pub fn fix_moonbit_whitespace(
  source : String,
  trailing : Bool,
  tab_width : Int32?,
  final_newline : Bool,
) -> String raise {
  let view = moonbit_lex(source)
  validate_moonbit_view(view)
  let chars = source.to_array()
  let remove = Array::make(chars.length(), false)
  if trailing {
    let mut start = 0
    for i in 0..<=chars.length() {
      if i == chars.length() || chars[i] == '\n' {
        let mut end = i
        if end > start && chars[end - 1] == '\r' {
          end -= 1
        }
        let mut last = end
        while last > start &&
              (chars[last - 1] == ' ' || chars[last - 1] == '\t') {
          last -= 1
        }
        for j in last..<end {
          if !view.literal_mask[j] {
            remove[j] = true
          }
        }
        start = i + 1
      }
    }
  }
  let out = StringBuilder()
  for i in 0..<chars.length() {
    if remove[i] {
      continue
    }
    if chars[i] == '\t' && !view.literal_mask[i] {
      match tab_width {
        Some(width) => {
          if width < 1 {
            raise Failure("tab width must be positive")
          }
          out.write_string(" ".repeat(width))
        }
        None => out.write_char(chars[i])
      }
    } else {
      out.write_char(chars[i])
    }
  }
  let fixed = out.to_string()
  if final_newline &&
    !fixed.is_empty() &&
    !fixed.has_suffix("\n") &&
    !view.ends_in_raw {
    return fixed + (if source.contains("\r\n") { "\r\n" } else { "\n" })
  }
  fixed
}
