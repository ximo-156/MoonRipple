///|
test "reject dry-run without fix before scanning or writing a cache" {
  try
    parse_args([
      "moonlint", "--dry-run", "--incremental", "--cache-file", "cache.json",
    ])
  catch {
    error =>
      assert_eq(@lib.error_message(error), "--dry-run only applies to --fix")
  } noraise {
    _ => fail("应在解析参数时拒绝缺少 --fix 的 --dry-run")
  }
}

///|
#cfg(all(target="native", not(platform="windows")))
#borrow(path)
extern "C" fn test_chmod(path : Bytes, mode : Int32) -> Int32 = "chmod"

///|
#cfg(all(target="native", not(platform="windows")))
test "fix validates later paths and temporary creation before replacing any source" {
  let config =
    #|{"rules":[],"file_rules":[{"id":"file/ws","severity":"error","message":"ws","extensions":[".ts"],"check":{"no_trailing_whitespace":true}}]}
  guard @lib.parse_config(config) is Ok(cfg) else { fail("测试配置无效") }
  let dir = "/tmp/moonlint-fix-\{@env.now()}"
  let a = "\{dir}/a.ts"
  let sub = "\{dir}/z.ts"
  let b = "\{sub}/b.ts"
  let original = "const x = 1;   \n"
  @fs.create_dir(dir)
  defer {
    @fs.remove_file(b) catch {
      _ => ()
    }
    @fs.remove_dir(sub) catch {
      _ => ()
    }
    @fs.remove_file(a) catch {
      _ => ()
    }
    @fs.remove_dir(dir) catch {
      _ => ()
    }
  }
  let root = @lib.canonical_root(dir)
  @fs.write_string_to_file(a, original)
  @fs.create_dir(sub)
  fn fix(files : Array[String], dry_run : Bool) -> Unit raise {
    apply_fixes(root, files, cfg.file_rules, cfg.scope, None, dry_run)
  }
  try fix(["a.ts", "z.ts"], false) catch {
    err =>
      assert_true(@lib.error_message(err).contains("unsafe source path: z.ts"))
  } noraise {
    _ => fail("应拒绝非普通文件")
  }
  assert_eq(@fs.read_file_to_string(a), original)
  @fs.write_string_to_file(b, original)
  let files = ["a.ts", "z.ts/b.ts", "a.ts"]
  // 仅修改本测试新建的 ASCII 临时子目录；特权用户可能仍能写入。
  let path = Bytes::makei(sub.length(), i => sub[i].to_byte()) + b"\x00"
  assert_eq(test_chmod(path, 0o555), 0)
  defer ignore(test_chmod(path, 0o755))
  fix(files, true)
  assert_eq(@fs.read_file_to_string(a), original)
  assert_eq(@fs.read_file_to_string(b), original)
  try @fs.write_string_to_file("\{sub}/probe", "") catch {
    _ => {
      try fix(files, false) catch {
        err => assert_true(@lib.error_message(err).contains("mkstemp"))
      } noraise {
        _ => fail("应在写入前发现只读目录")
      }
      assert_eq(@fs.read_file_to_string(a), original)
      assert_eq(@fs.read_file_to_string(b), original)
    }
  } noraise {
    _ => @fs.remove_file("\{sub}/probe")
  }
  assert_eq(test_chmod(path, 0o755), 0)
  fix(files, false)
  assert_eq(@fs.read_file_to_string(a), "const x = 1;\n")
  assert_eq(@fs.read_file_to_string(b), "const x = 1;\n")
  assert_eq(@fs.read_dir(dir).length(), 2)
  assert_eq(@fs.read_dir(sub).length(), 1)
}
