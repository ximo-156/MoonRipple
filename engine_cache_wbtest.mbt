///|
fn cleanup_cached_project(dir : String) -> Unit {
  @fs.remove_file("\{dir}/consumer.mts") catch {
    _ => ()
  }
  @fs.remove_file("\{dir}/api.ts") catch {
    _ => ()
  }
  @fs.remove_dir(dir) catch {
    _ => ()
  }
}

///|
fn cached_export_scan(
  root : String,
  cache : Cache?,
  aliases : Array[(String, String)],
) -> (LintResult, Cache) raise {
  lint_selected_cached_with(
    root,
    Tree,
    ["api.ts"],
    [],
    [],
    [
      {
        id: "imports/no-unused-exports",
        severity: Error,
        message: "unused export",
        extensions: [".ts"],
        check: NoUnusedExports,
        scope: Scope::empty(),
      },
    ],
    Scope::empty(),
    cache,
    aliases,
  )
}

///|
test "incremental checks refresh dependencies outside the selected extensions" {
  let dir = "tmp_lint_cached_context"
  @fs.create_dir(dir)
  defer cleanup_cached_project(dir)
  @fs.write_string_to_file("\{dir}/api.ts", "export const live = 1;\n")
  let consumer = "\{dir}/consumer.mts"
  @fs.write_string_to_file(consumer, "import { live } from './api';\nlive();\n")
  let (first, cache) = cached_export_scan(dir, None, [])
  assert_eq(first.findings.length(), 0)
  assert_eq(first.context_files_scanned, 1)
  let (unchanged, repeated) = cached_export_scan(
    dir,
    Cache::parse(cache.render()),
    [],
  )
  assert_eq(unchanged.context_files_scanned, 1)
  assert_eq(
    repeated.get_structural().unwrap().key,
    cache.get_structural().unwrap().key,
  )
  @fs.write_string_to_file(consumer, "const other = 2;\n")
  let (fresh, _) = cached_export_scan(dir, None, [])
  assert_eq(fresh.findings.length(), 1)
  let (edited, updated) = cached_export_scan(dir, Some(cache), [])
  assert_eq(edited.findings.length(), fresh.findings.length())
  @fs.remove_file(consumer)
  let (deleted, without_consumer) = cached_export_scan(dir, Some(updated), [])
  assert_eq(deleted.context_files_scanned, 0)
  assert_eq(deleted.findings.length(), 1)
  @fs.write_string_to_file(consumer, "import { live } from './api';\nlive();\n")
  let (added, _) = cached_export_scan(dir, Some(without_consumer), [])
  assert_eq(added.findings.length(), 0)
}

///|
test "unreadable context cannot reuse a previous structural verdict" {
  let dir = "tmp_lint_cached_unreadable"
  @fs.create_dir(dir)
  defer cleanup_cached_project(dir)
  @fs.write_string_to_file("\{dir}/api.ts", "export const live = 1;\n")
  let (_, cache) = cached_export_scan(dir, None, [])
  @fs.write_bytes_to_file("\{dir}/consumer.mts", b"\xff")
  let (failed, updated) = cached_export_scan(dir, Some(cache), [])
  assert_eq(failed.context_files_failed, 1)
  assert_eq(failed.findings.length(), 0)
  assert_true(updated.get_structural() is None)
}

///|
test "incremental checks respect alias changes without source edits" {
  let dir = "tmp_lint_cached_alias"
  @fs.create_dir(dir)
  defer cleanup_cached_project(dir)
  @fs.write_string_to_file("\{dir}/api.ts", "export const live = 1;\n")
  @fs.write_string_to_file(
    "\{dir}/consumer.mts",
    "import { live } from '@/api';\nlive();\n",
  )
  let (first, cache) = cached_export_scan(dir, None, [])
  assert_eq(first.findings.length(), 1)
  let aliases = [("@", "")]
  let (fresh, _) = cached_export_scan(dir, None, aliases)
  assert_eq(fresh.findings.length(), 0)
  let (updated, _) = cached_export_scan(dir, Some(cache), aliases)
  assert_eq(updated.findings.length(), fresh.findings.length())
}

///|
test "incremental file findings cannot move to a different path" {
  fn scan(previous : Cache?) -> (LintResult, Cache) raise {
    lint_selected_cached(
      "examples/demo/src",
      Tree,
      ["app.ts"],
      [cache_test_rule("no-console", Contains("console"), None)],
      [],
      [],
      Scope::empty(),
      previous,
    )
  }
  let (fresh, cache) = scan(None)
  guard fresh.findings is [finding] else { fail("应有一条逐文件诊断") }
  let hash = cache.get("app.ts").unwrap().hash
  cache.put("app.ts", hash, [{ ..finding, file: "other.ts", }])
  let (again, _) = scan(Cache::parse(cache.render()))
  assert_eq(again.findings.length(), 1)
  assert_eq(again.findings[0].file, fresh.findings[0].file)
  assert_eq(again.findings[0].snippet, fresh.findings[0].snippet)
}

///|
test "incremental structural findings cannot target context-only files" {
  let dir = "tmp_lint_cached_context_path"
  @fs.create_dir(dir)
  defer cleanup_cached_project(dir)
  @fs.write_string_to_file("\{dir}/api.ts", "export const live = 1;\n")
  @fs.write_string_to_file("\{dir}/consumer.mts", "const other = 2;\n")
  let (fresh, cache) = cached_export_scan(dir, None, [])
  let entry = cache.get_structural().unwrap()
  guard entry.findings is [finding] else { fail("应有一条结构诊断") }
  cache.put_structural(entry.key, [{ ..finding, file: "consumer.mts", }])
  let (again, _) = cached_export_scan(dir, Cache::parse(cache.render()), [])
  assert_eq(again.findings.length(), 1)
  assert_eq(again.findings[0].file, fresh.findings[0].file)
  assert_eq(again.findings[0].snippet, fresh.findings[0].snippet)
}
