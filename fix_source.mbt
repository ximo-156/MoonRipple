///|
/// Return the host's UTC calendar date for default exception-expiry checks.
/// The explicit CLI date override remains available for deterministic CI tests.
pub fn utc_date() -> String raise NativeError {
  let (bytes, _) = native_operation(10, b"", b"", 0)
  native_utf8(bytes, "UTC date")
}

///|
/// Read fix input strictly, preserving its BOM and rejecting unsafe paths.
pub fn read_fix_source(root : String, rel : String) -> String raise {
  validate_fix_path(root, rel)
  read_source(join_path(root, rel))
}

///|
/// 预检修复目标并在同一目录试建、清理临时文件，不保证之后的替换成功。
#internal(moonlint_cli)
pub fn preflight_fix_write(root : String, rel : String) -> Unit raise {
  validate_fix_path(root, rel)
  let path = native_os_string(join_path(root, rel), "atomic-write path")
  let _ = native_operation(11, path, b"", 0)
}
