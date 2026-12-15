///|
fn moonbit_test_rules(check : StructuralCheck) -> Array[StructuralRule] {
  [structural("test/code", Severity::warning(), "code policy", [".mbt"], check)]
}

///|
test "MoonBit empty block marker is not documentation" {
  let decls = scan_moonbit_decls("///|\npub fn empty() -> Unit {}\n")
  assert_eq(decls.length(), 1)
  assert_false(decls[0].has_doc)
  let documented = scan_moonbit_decls(
    "///|\n/// Real docs.\npub fn good() -> Unit {}\n",
  )
  assert_true(documented[0].has_doc)
}

///|
test "MoonBit raw quotes and interpolated text do not leak brace depth" {
  let raw =
    #|let template : String =
    #|  #|"
    #|pub fn after() -> Unit {}
  let decls = scan_moonbit_decls(raw)
  assert_eq(decls.length(), 2)
  assert_eq(decls[1].name, "after")
  let multiline =
    #|fn template() -> String {
    #|  $|{
    #|}
    #|pub fn after() -> Unit {}
  let found = scan_moonbit_decls(multiline)
  assert_eq(found.length(), 2)
  assert_eq(found[1].name, "after")
}

///|
test "MoonBit literal call text and qualified user methods are not builtin calls" {
  let src =
    #|fn text() -> String {
    #|  #|panic("text") println("text") value.unwrap()
    #|}
    #|fn Foo::panic(self : Foo) -> Unit {}
    #|fn Foo::println(self : Foo) -> Unit {}
    #|fn Foo::unwrap(self : Foo) -> Unit {}
    #|fn call() -> Unit { Foo::panic(); Foo::println() }
  for check in [MoonbitNoPanic, MoonbitNoPrintln, MoonbitNoUnwrap] {
    assert_eq(
      analyze_moonbit([("a.mbt", src)], moonbit_test_rules(check)).length(),
      0,
    )
  }
}

///|
test "MoonBit calls after strings and inside interpolations are found" {
  let src =
    #|fn run(value : Int?) -> String {
    #|  ignore("prefix"); panic()
    #|  ignore("prefix"); println("output")
    #|  let _ = "prefix"; value.unwrap()
    #|  "\{value.unwrap()}"
    #|}
  assert_eq(
    analyze_moonbit([("a.mbt", src)], moonbit_test_rules(MoonbitNoPanic)).length(),
    1,
  )
  assert_eq(
    analyze_moonbit([("a.mbt", src)], moonbit_test_rules(MoonbitNoPrintln)).length(),
    1,
  )
  let findings = analyze_moonbit(
    [("a.mbt", src)],
    moonbit_test_rules(MoonbitNoUnwrap),
  )
  assert_eq(findings.length(), 2)
  assert_eq(findings[0].line, 4)
  assert_eq(findings[1].line, 5)
  assert_true(findings[0].column > 1)
}

///|
test "MoonBit interpolations preserve nested code but not text for declarations" {
  let src =
    #|fn text(value : Int?) -> String {
    #|  $|literal { } " // text \{if true { value.unwrap() } else { 0 }}
    #|}
    #|pub fn after() -> Unit {}
  let view = moonbit_lex(src)
  assert_true(view.issues.is_empty())
  assert_true(view.code.contains("value.unwrap()"))
  assert_false(view.declarations.contains("value.unwrap()"))
  assert_eq(scan_moonbit_decls(src).length(), 2)
  assert_eq(
    analyze_moonbit([("a.mbt", src)], moonbit_test_rules(MoonbitNoUnwrap)).length(),
    1,
  )
}

///|
test "MoonBit byte interpolations do not hide following top-level tests" {
  let braces =
    #|let left : Bytes = b"\{"{"}"
    #|test "visible" { assert_true(true) }
    #|let right : Bytes = b"\{"}"}"
  let brackets =
    #|let left : Bytes = b"\{"["}"
    #|test "visible" { assert_true(true) }
    #|let right : Bytes = b"\{"]"}"
  let parentheses =
    #|let left : Bytes = b"\{"("}"
    #|test "visible" { assert_true(true) }
    #|let right : Bytes = b"\{")"}"
  let nested =
    #|let left : Bytes = b"\{"\{"{"}"}"
    #|test "visible" { assert_true(true) }
    #|let right : Bytes = b"\{b"\{"}"}"}"
  for source in [braces, brackets, parentheses, nested] {
    let view = moonbit_lex(source)
    assert_true(view.issues.is_empty())
    assert_eq(
      view.declarations.split("\n").to_array()[0].trim(),
      "let left : Bytes = b",
    )
    assert_eq(
      view.declarations.split("\n").to_array()[2].trim(),
      "let right : Bytes = b",
    )
    let decls = scan_moonbit_decls_view(view)
    assert_eq(decls.length(), 3)
    assert_eq(decls[1].kind, MTest)
    assert_true(impact_mbt_source_contains_tests("lib.mbt", source))
  }
}

///|
test "MoonBit byte interpolation code is checked without treating literal text as calls" {
  let source =
    #|fn bytes(value : Int?) -> Bytes {
    #|  b"panic() \{if true { value.unwrap() } else { 0 }}"
    #|}
    #|pub fn after() -> Unit {}
  let view = moonbit_lex(source)
  assert_true(view.issues.is_empty())
  assert_true(view.code.contains("value.unwrap()"))
  assert_false(view.code.contains("panic()"))
  assert_false(view.declarations.contains("value.unwrap()"))
  assert_eq(scan_moonbit_decls_view(view).length(), 2)
  let findings = analyze_moonbit(
    [("a.mbt", source)],
    moonbit_test_rules(MoonbitNoUnwrap),
  )
  assert_eq(findings.length(), 1)
  assert_eq(findings[0].line, 2)
  assert_eq(
    analyze_moonbit([("a.mbt", source)], moonbit_test_rules(MoonbitNoPanic)).length(),
    0,
  )
}

///|
test "MoonBit whitespace fixes preserve byte interpolation contents and nested strings" {
  let source =
    #|\tlet left : Bytes = b"\{"{\t  "}"\t
    #|test "visible" { assert_true(true) }\t
    #|let right : Bytes = b"\{"}\t  "}"
  // Use actual tabs both in code and in the interpolation's nested literal.
  let source = source.replace_all(old="\\t", new="\t")
  let fixed = fix_moonbit_whitespace(source, true, Some(2), true)
  assert_true(fixed.has_prefix("  let left"))
  assert_true(fixed.contains("b\"\\{\"{\t  \"}\"\n"))
  assert_true(fixed.contains("b\"\\{\"}\t  \"}\"\n"))
  assert_true(fixed.contains("test \"visible\" { assert_true(true) }\n"))
  assert_eq(fix_moonbit_whitespace(fixed, true, Some(2), true), fixed)
}

///|
test "MoonBit escaped byte interpolation and character braces stay literal" {
  let source =
    #|let escaped : Bytes = b"\\{panic()}"
    #|let brace : Byte = b'{'
    #|let quote : Char = '"'
    #|test "visible" { assert_true(true) }
  let view = moonbit_lex(source)
  assert_true(view.issues.is_empty())
  assert_false(view.code.contains("panic()"))
  assert_eq(scan_moonbit_decls_view(view).length(), 4)
  assert_true(impact_mbt_source_contains_tests("lib.mbt", source))
}

///|
test "MoonBit top-level test bodies are exempt from call policies" {
  let src =
    #|test "allowed" { panic(); println("output"); value.unwrap() }
    #|fn run() -> Unit { panic() }
  let findings = analyze_moonbit(
    [("a.mbt", src)],
    moonbit_test_rules(MoonbitNoPanic),
  )
  assert_eq(findings.length(), 1)
  assert_eq(findings[0].line, 2)
  assert_eq(
    analyze_moonbit([("a.mbt", src)], moonbit_test_rules(MoonbitNoPrintln)).length(),
    0,
  )
}

///|
test "MoonBit TODO checks see actual inline comments not raw string text" {
  let src =
    #|fn run() -> Unit {
    #|  let s = "// TODO: literal"
    #|  let t =
    #|    #|// FIXME: literal
    #|  ignore(s); ignore(t) // TODO: real
    #|  // FIXME later
    #|  /// a note about TODO markers
    #|  // TODOS are plural
    #|}
  let findings = analyze_moonbit(
    [("a.mbt", src)],
    moonbit_test_rules(MoonbitNoTodo),
  )
  assert_eq(findings.length(), 2)
  assert_eq(findings[0].line, 5)
  assert_eq(findings[1].line, 6)
}

///|
test "MoonBit suberror documentation and qualified receiver are indexed" {
  let src =
    #|pub(all) suberror MissingError { MissingError(String) }
    #|///|
    #|/// Method docs.
    #|pub fn Foo::method(self : Foo) -> Unit {}
  let decls = scan_moonbit_decls(src)
  assert_eq(decls.length(), 2)
  assert_eq(decls[0].kind, MSuberror)
  assert_eq(decls[1].receiver, "Foo")
  assert_true(decls[1].has_doc)
  assert_eq(
    analyze_moonbit(
      [("a.mbt", src)],
      moonbit_test_rules(MoonbitRequirePublicDoc),
    ).length(),
    1,
  )
}

///|
test "MoonBit multiline attributes preserve preceding documentation" {
  let src =
    #|///|
    #|/// Method docs.
    #|#deprecated(
    #|  "Use newer instead"
    #|)
    #|pub fn old_method() -> Unit {}
  assert_true(scan_moonbit_decls(src)[0].has_doc)
}

///|
test "MoonBit incomplete lexical inputs do not pass as complete" {
  assert_false(moonbit_lex("let s = \"unfinished\n").issues.is_empty())
  assert_false(moonbit_lex("/* unfinished").issues.is_empty())
  assert_false(moonbit_lex("let s = \"\\{value").issues.is_empty())
  assert_true(moonbit_lex("let s =\n  #|\"\n").issues.is_empty())
}

///|
test "MoonBit safe fixes keep raw and interpolated literal bytes intact" {
  let src =
    #|fn text() -> String {   
    #|  #|payload  
    #|}
    #|fn other() -> String {   
    #|  $|payload  
    #|}
  let fixed = fix_moonbit_whitespace(src, true, Some(4), true)
  assert_true(fixed.contains("#|payload  \n"))
  assert_true(fixed.contains("$|payload  \n"))
  assert_false(fixed.contains("{   \n"))
  assert_eq(fix_moonbit_whitespace(fixed, true, Some(4), true), fixed)
  let tabs = "\tlet s = \"a\tb\"\n\t#|a\tb\t  \n"
  let replaced = fix_moonbit_whitespace(tabs, true, Some(2), false)
  assert_true(replaced.contains("\"a\tb\""))
  assert_true(replaced.contains("#|a\tb\t  \n"))
  assert_true(replaced.has_prefix("  let"))
}

///|
test "MoonBit safe fixes preserve CRLF and skip final raw content newline" {
  let src = "let value = 1  \r\nlet other = 2"
  assert_eq(
    fix_moonbit_whitespace(src, true, None, true),
    "let value = 1\r\nlet other = 2\r\n",
  )
  for
    raw in [
      "let value =\n  #|payload  ", "let value = #|payload\t  ", "let value = $|payload\t  ",
    ] {
    assert_eq(fix_moonbit_whitespace(raw, true, Some(4), true), raw)
  }
}

///|
test "MoonBit same-line test blocks are exempt from call and TODO rules" {
  let src =
    #|pub fn value() -> Int { 42 }; test "same line" {
    #|  // TODO: inside the test
    #|  panic()
    #|  println("output")
    #|  Option::None.unwrap()
    #|}
    #|fn run() -> Unit { panic() }
  let panic_findings = analyze_moonbit(
    [("a.mbt", src)],
    moonbit_test_rules(MoonbitNoPanic),
  )
  assert_eq(panic_findings.length(), 1)
  assert_eq(panic_findings[0].line, 7)
  assert_eq(
    analyze_moonbit([("a.mbt", src)], moonbit_test_rules(MoonbitNoPrintln)).length(),
    0,
  )
  assert_eq(
    analyze_moonbit([("a.mbt", src)], moonbit_test_rules(MoonbitNoUnwrap)).length(),
    0,
  )
  assert_eq(
    analyze_moonbit([("a.mbt", src)], moonbit_test_rules(MoonbitNoTodo)).length(),
    0,
  )
}

///|
test "MoonBit lint recognizes all MoonBit whitespace characters" {
  for space in ["\u{00A0}", "\u{3000}", "\u{FEFF}"] {
    let naming = analyze_moonbit(
      [("a.mbt", "// lead\n\{space}pub fn BadName() -> Unit {}\n")],
      moonbit_test_rules(MoonbitNaming),
    )
    assert_eq(naming.length(), 1)
    let calls = analyze_moonbit(
      [("a.mbt", "fn run() -> Unit { panic\{space}() }\n")],
      moonbit_test_rules(MoonbitNoPanic),
    )
    assert_eq(calls.length(), 1)
    let tests = analyze_moonbit(
      [("a.mbt", "// lead\n\{space}test { panic() }\n")],
      moonbit_test_rules(MoonbitNoPanic),
    )
    assert_eq(tests.length(), 0)
  }
  let todo = analyze_moonbit(
    [("a.mbt", "//\u{00A0}TODO: fix\n")],
    moonbit_test_rules(MoonbitNoTodo),
  )
  assert_eq(todo.length(), 1)
}

///|
test "MoonBit reference-qualified public methods are scanned" {
  let documented = "///|\n/// Writes a value.\npub fn[T : Show] &Logger::write_object(self : &Logger, value : T) -> Unit {}\n"
  validate_moonbit_source(documented)
  let decls = scan_moonbit_decls(documented)
  assert_eq(decls.length(), 1)
  assert_eq(decls[0].kind, MFn)
  assert_eq(decls[0].name, "write_object")
  assert_eq(decls[0].receiver, "&Logger")
  assert_true(decls[0].has_doc)
  let undocumented = "pub fn[T : Show] &Logger::write_iter(self : &Logger, values : Iter[T]) -> Unit {}\n"
  validate_moonbit_source(undocumented)
  let missing = scan_moonbit_decls(undocumented)
  assert_eq(missing.length(), 1)
  assert_eq(missing[0].name, "write_iter")
  assert_eq(
    analyze_moonbit(
      [("a.mbt", undocumented)],
      moonbit_test_rules(MoonbitRequirePublicDoc),
    ).length(),
    1,
  )
}
