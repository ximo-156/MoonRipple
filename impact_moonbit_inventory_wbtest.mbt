///|
test "moonbit inventory includes inline tests and executable documentation" {
  assert_true(
    impact_mbt_source_contains_tests(
      "lib.mbt", "test \"inline\" { assert_true(true) }",
    ),
  )
  assert_true(
    !impact_mbt_source_contains_tests(
      "lib.mbt", "// test \"comment\" {}\nlet s = \"test {}\"",
    ),
  )
  assert_true(
    impact_mbt_source_contains_tests(
      "README.mbt.md", "```mbt test\ntest { assert_true(true) }\n```",
    ),
  )
  assert_true(
    impact_mbt_source_contains_tests(
      "README.mbt.md", "```mbt check\ntest {}\n```",
    ),
  )
  assert_true(
    impact_mbt_source_contains_tests(
      "lib.mbt", "/// ```mbt test\n/// test { assert_true(true) }\n/// ```\npub fn f() -> Unit {}",
    ),
  )
  assert_true(
    !impact_mbt_source_contains_tests("README.md", "```mbt test\ntest {}\n```"),
  )
  assert_true(
    impact_mbt_source_contains_tests(
      "lib.mbt", "/// ```mbt check\n/// test {}\n/// ```\npub fn f() -> Unit {}",
    ),
  )
}

///|
test "moonbit inventory finds tests after same-line declarations" {
  for
    source in [
      "pub fn value() -> Int { 42 }; test { assert_eq(value(), 42) }\n", "pub fn value() -> Int {\n  42\n}; test { assert_eq(value(), 42) }\n",
      "let value = 42; test { assert_eq(value, 42) }\n", "#cfg(target=\"native\")\ntest { assert_true(true) }\n",
      "let open_brace = #| {\ntest {}\nlet close_brace = #| }\n",
    ] {
    assert_true(impact_mbt_source_contains_tests("lib.mbt", source))
  }
  for
    source in [
      "pub fn contest() -> Unit {}\n", "let text = \"test {}\"; pub fn value() -> Int { 42 }\n",
      "pub fn value() -> Int { 42 }; // test { assert_true(true) }\n", "let text =\n  #| test { }\n",
      "let text = #| test { }\n", "let text = @test.fixture()\n",
    ] {
    assert_false(impact_mbt_source_contains_tests("lib.mbt", source))
  }
}

///|
test "moonbit documentation inventory accepts fence lengths whitespace and language case" {
  for
    (fence, info) in [
      ("````", "mbt check"),
      ("~~~~", "mbt check"),
      ("```", "mbt\tcheck"),
      ("```", "mbt \tcheck"),
      ("```", "moonbit\tcheck"),
      ("```", "MoonBit check"),
      ("```", " mbt CHECK"),
      ("```", "mbt  check"),
    ] {
    let body = fence + info + "\ntest { assert_true(true) }\n" + fence
    assert_true(impact_mbt_source_contains_tests("README.mbt.md", body))
    let doc = "/// " +
      fence +
      info +
      "\n/// test { assert_true(true) }\n/// " +
      fence +
      "\npub fn value() -> Int { 42 }\n"
    assert_true(impact_mbt_source_contains_tests("lib.mbt", doc))
  }
  for info in ["typescript check", "mbt", "mbt unchecked", "mbtest check"] {
    assert_false(
      impact_mbt_source_contains_tests("README.mbt.md", "```" + info + "\n```"),
    )
  }
}

///|
test "workspace inline-only consumer stays selected across a module dependency" {
  let sources = [
    ("moon.work", "members = [\"shared\", \"app\", \"isolated\"]\n"),
    ("shared/moon.mod", "name = \"fixture/shared\"\n"),
    ("shared/moon.pkg", ""),
    ("shared/lib.mbt", "pub fn value() -> Int { 42 }\n"),
    ("app/moon.mod", "name = \"fixture/app\"\n"),
    ("app/moon.pkg", "import { \"fixture/shared\", }\n"),
    (
      "app/lib.mbt", "pub fn value() -> Int { @shared.value() }; test { assert_eq(value(), 42) }\n",
    ),
    ("isolated/moon.mod", "name = \"fixture/isolated\"\n"),
    ("isolated/moon.pkg", ""),
    ("isolated/lib_test.mbt", "test { assert_true(true) }\n"),
  ]
  let plan = impact_mbt_workspace_plan(sources, ["shared/lib.mbt"])
  assert_eq(plan.strategy, "related")
  assert_eq(plan.tests, ["app"])
  assert_eq(plan.inventory, ["app", "isolated"])
  assert_eq(plan.affected, ["app", "shared"])
  assert_true(plan.issues.is_empty())
  assert_eq(plan.traces.length(), 1)
  assert_eq(plan.traces[0].chain[1].kind, "imports")
  assert_eq(plan.traces[0].chain[1].dependent, "app")
}

///|
test "workspace byte interpolation tests remain in inventory and selection" {
  let consumer =
    #|let left : Bytes = b"\{"{"}"
    #|test "downstream" { assert_eq(@shared.value(), 42) }
    #|let right : Bytes = b"\{"}"}"
  let sources = [
    ("moon.work", "members = [\"shared\", \"app\", \"isolated\"]\n"),
    ("shared/moon.mod", "name = \"fixture/shared\"\n"),
    ("shared/moon.pkg", ""),
    ("shared/lib.mbt", "pub fn value() -> Int { 42 }\n"),
    ("shared/lib_wbtest.mbt", "test { assert_true(true) }\n"),
    ("app/moon.mod", "name = \"fixture/app\"\n"),
    ("app/moon.pkg", "import { \"fixture/shared\", }\n"),
    ("app/lib.mbt", consumer),
    ("isolated/moon.mod", "name = \"fixture/isolated\"\n"),
    ("isolated/moon.pkg", ""),
    ("isolated/lib_test.mbt", "test { assert_true(true) }\n"),
  ]
  for changed in ["shared/lib.mbt", "app/lib.mbt"] {
    let plan = impact_mbt_workspace_plan(sources, [changed])
    assert_eq(plan.strategy, "related")
    assert_eq(plan.inventory, ["app", "isolated", "shared"])
    assert_true(plan.issues.is_empty())
    assert_true(plan.reasons.is_empty())
    if changed == "shared/lib.mbt" {
      assert_eq(plan.tests, ["app", "shared"])
      assert_eq(plan.affected, ["app", "shared"])
      assert_eq(plan.traces[0].chain[1].kind, "imports")
    } else {
      assert_eq(plan.tests, ["app"])
      assert_eq(plan.affected, ["app"])
    }
  }
}

///|
test "byte interpolation expressions and text cannot invent inline tests" {
  let literals =
    #|let text : Bytes = b"test \{"test { }"}"
    #|let quoted : Bytes = b"test \{b"test { }"}"
    #|let escaped : Bytes = b"\\{test { }}"
  assert_false(impact_mbt_source_contains_tests("lib.mbt", literals))
  // Incomplete interpolation must stay conservative rather than hide a package.
  assert_true(
    impact_mbt_source_contains_tests("lib.mbt", "let text = b\"\\{value\n"),
  )
}

///|
test "source directory maps module import names to disk packages" {
  for
    descriptor in [
      ("moon.mod", "name = \"demo/mod\"\nsource = \"src\"\n"),
      ("moon.mod.json", "{\"name\":\"demo/mod\",\"source\":\"src\"}"),
    ] {
    let sources = [
      descriptor,
      ("src/base/moon.pkg", ""),
      (
        "src/base/base.mbt", "pub fn value() -> Int { 1 }\ntest { assert_eq(value(), 1) }",
      ),
      ("src/use/moon.pkg", "import { \"demo/mod/base\", }"),
      ("src/use/use.mbt", "test { assert_true(true) }"),
      ("src/doc/moon.pkg", ""),
      ("src/doc/README.mbt.md", "```mbt test\ntest {}\n```"),
    ]
    let plan = impact_moonbit_plan_from(
      "/fixture",
      sources.map(p => p.0),
      sources,
      ["src/base/base.mbt"],
      "explicit",
      [],
    )
    assert_eq(plan.strategy, "related")
    assert_eq(plan.tests, ["src/base", "src/use"])
    assert_eq(plan.inventory, ["src/base", "src/doc", "src/use"])
  }
}

///|
test "nested modules resolve source directories independently" {
  let sources = [
    ("moon.mod", "name = \"demo/root\"\nsource = \"src\""),
    ("other/moon.mod", "name = \"demo/other\"\nsource = \"code\""),
    ("other/code/base/moon.pkg", ""),
    ("other/code/base/value.mbt", "test {}"),
    ("other/code/use/moon.pkg", "import { \"demo/other/base\", }"),
    ("other/code/use/value.mbt", "test {}"),
  ]
  let plan = impact_moonbit_plan_from(
    "/fixture",
    sources.map(p => p.0),
    sources,
    ["other/code/base/value.mbt"],
    "explicit",
    [],
  )
  assert_eq(plan.tests, ["other/code/base", "other/code/use"])
}

///|
test "unsupported source layout requests full even with no static inventory" {
  let sources = [
    ("moon.mod", "name = \"demo/mod\"\nsource = \"../escape\""),
    ("moon.pkg", ""),
    ("lib.mbt", "pub fn f() -> Unit {}"),
  ]
  let plan = impact_moonbit_plan_from(
    "/fixture",
    sources.map(p => p.0),
    sources,
    ["lib.mbt"],
    "explicit",
    [],
  )
  assert_eq(plan.strategy, "full")
  assert_true(!plan.issues.is_empty())
}

///|
test "legacy JSON manifests preserve source test and whitebox edges" {
  let sources = [
    ("moon.mod.json", "{\"name\":\"demo/mod\"}"),
    ("base/moon.pkg.json", "{}"),
    ("base/value.mbt", "test {}"),
    (
      "normal/moon.pkg.json", "{\"import\":[{\"path\":\"demo/mod/base\",\"alias\":\"b\"}]}",
    ),
    ("normal/value.mbt", "test {}"),
    ("black/moon.pkg.json", "{\"test-import\":[\"demo/mod/base\"]}"),
    ("black/value.mbt", "test {}"),
    ("white/moon.pkg.json", "{\"wbtest-import\":[\"demo/mod/base\"]}"),
    ("white/value.mbt", "test {}"),
  ]
  let plan = impact_moonbit_plan_from(
    "/fixture",
    sources.map(p => p.0),
    sources,
    ["base/value.mbt"],
    "explicit",
    [],
  )
  assert_eq(plan.strategy, "related")
  assert_eq(plan.tests, ["base", "black", "normal", "white"])
  assert_eq(impact_mbt_manifest_imports("{\"import\":false}", "import"), None)
  assert_eq(impact_mbt_manifest_imports("{\"import\":[17]}", "import"), None)
}

///|
test "manifest metadata comments and quoted import text cannot invent dependencies" {
  let source = "// import { \"demo/ghost\", }\n" +
    "description = \"import { ignored }\"\n" +
    "import { \"demo/mod/base\" @deep/b, // ignored \"quote\n}\n" +
    "#cfg(target=\"native\")\nimport { \"demo/mod/native\", } for \"wbtest\""
  assert_eq(
    impact_mbt_manifest_imports(source, "import"),
    Some(["demo/mod/base"]),
  )
  assert_eq(
    impact_mbt_manifest_imports(source, "wbtest-import"),
    Some(["demo/mod/native"]),
  )
  assert_eq(
    impact_mbt_manifest_imports("import { unknown_expression }", "import"),
    None,
  )
}

///|
test "workspace membership changes always request full regression" {
  let plan = impact_mbt_fixture_plan(["moon.work"])
  assert_eq(plan.strategy, "full")
  assert_true(plan.reasons.contains("global-input-changed: moon.work"))
}

///|
test "root-like module source paths map to the module root" {
  for
    descriptor in [
      ("moon.mod", "name = \"demo/mod\"\nsource = \"./\"\n"),
      ("moon.mod", "name = \"demo/mod\"\nsource = \"././\"\n"),
      ("moon.mod.json", "{\"name\":\"demo/mod\",\"source\":\"./\"}"),
    ] {
    let sources = [
      descriptor,
      ("moon.pkg", ""),
      ("lib.mbt", "pub fn value() -> Int { 1 }\ntest { assert_eq(value(), 1) }"),
    ]
    let plan = impact_moonbit_plan_from(
      "/fixture",
      sources.map(pair => pair.0),
      sources,
      ["lib.mbt"],
      "explicit",
      [],
    )
    assert_eq(plan.strategy, "related")
    assert_eq(plan.tests, [""])
    assert_true(plan.issues.is_empty())
  }
}

///|
test "workspace root members accept dot-only paths" {
  let sources = [
    ("moon.work", "members = [\"././\"]\n"),
    ("moon.mod", "name = \"fixture/work\""),
    ("moon.pkg", ""),
    ("lib.mbt", "pub fn value() -> Int { 1 }\ntest { assert_eq(value(), 1) }"),
  ]
  let plan = impact_moonbit_plan_from(
    "/fixture",
    sources.map(pair => pair.0),
    sources,
    ["lib.mbt"],
    "explicit",
    [],
  )
  assert_eq(plan.strategy, "related")
  assert_eq(plan.tests, [""])
  assert_true(plan.issues.is_empty())
}

///|
test "moonbit filesystem planning keeps packages named like JS noise dirs" {
  let dir = "tmp_impact_coverage_pkg"
  let cleanup = () => {
    @fs.remove_file("\{dir}/coverage/lib.mbt") catch {
      _ => ()
    }
    @fs.remove_file("\{dir}/coverage/moon.pkg") catch {
      _ => ()
    }
    @fs.remove_file("\{dir}/moon.mod") catch {
      _ => ()
    }
    @fs.remove_dir("\{dir}/coverage") catch {
      _ => ()
    }
    @fs.remove_dir(dir) catch {
      _ => ()
    }
  }
  cleanup()
  @fs.create_dir(dir) catch {
    _ => ()
  }
  @fs.create_dir("\{dir}/coverage") catch {
    _ => ()
  }
  @fs.write_string_to_file("\{dir}/moon.mod", "name = \"demo/mod\"\n") catch {
    _ => ()
  }
  @fs.write_string_to_file("\{dir}/coverage/moon.pkg", "") catch {
    _ => ()
  }
  @fs.write_string_to_file(
    "\{dir}/coverage/lib.mbt",
    "pub fn value() -> Int { 1 }\ntest { assert_eq(value(), 1) }\n",
  ) catch {
    _ => ()
  }
  let plan = impact_moonbit_plan(dir, ["coverage/lib.mbt"], "explicit", [])
  cleanup()
  assert_eq(plan.strategy, "related")
  assert_eq(plan.inventory, ["coverage"])
  assert_eq(plan.tests, ["coverage"])
}
