#!/usr/bin/env python3
"""Exercise the MoonImpact gate with a real, dependency-free MoonBit workspace."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
from subprocess import TimeoutExpired
import tempfile

from impact_moonbit_corpus import command, runner_result

SHARED_SOURCE = "shared/lib.mbt"
BYTE_CASES = [
    ("byte_braces", "byte braces inline", "{", "}"),
    ("byte_brackets", "byte brackets inline", "[", "]"),
    ("byte_parens", "byte parens inline", "(", ")"),
]
INVENTORY = sorted(["app", "docs", "guide", "isolated", "shared"] +
                   [name for name, _, _, _ in BYTE_CASES])
SELECTED = [name for name in INVENTORY if name != "isolated"]
EXPECTED_FAILURES = sorted([
    '[fixture/app] test lib.mbt:1 ("cross-module inline") failed',
    '[fixture/docs] test lib.mbt:2 ("comment doctest") failed',
    '[fixture/guide] test README.mbt.md:2 ("markdown doctest") failed',
] + [f'[fixture/{module}] test lib.mbt:2 ("{name}") failed'
     for module, name, _, _ in BYTE_CASES])
OUTLINE_ENTRY = re.compile(r'^\s*\d+\.\s+(\S+)\s', re.MULTILINE)


def byte_consumer(name, opening, closing):
    # These are legal interpolated byte strings containing nested string literals.
    # The paired delimiters used to leak into declaration depth and hide the test.
    return (
        'let left : Bytes = b"\\{"' + opening + '"}"\n'
        f'test "{name}" {{\n'
        '  assert_eq(@shared.value(), 42)\n'
        '  assert_eq(left, b"' + opening + '")\n'
        '  assert_eq(right, b"' + closing + '")\n'
        '}\n'
        'let right : Bytes = b"\\{"' + closing + '"}"\n'
    )


def write_fixture(root):
    files = {
        "moon.work": f"members = {json.dumps(INVENTORY)}\n",
        SHARED_SOURCE: "pub fn value() -> Int { 42 }\n",
        # A passing upstream test makes under-selection look successful.
        "shared/lib_wbtest.mbt": 'test "shared smoke" { assert_true(true) }\n',
        "isolated/lib_test.mbt": 'test "unrelated" { assert_true(true) }\n',
        "app/lib.mbt": (
            'pub fn value() -> Int { @shared.value() }; '
            'test "cross-module inline" { assert_eq(value(), 42) }\n'
        ),
        "docs/lib.mbt": (
            '/// ````mbt check\n'
            '/// test "comment doctest" { assert_eq(@shared.value(), 42) }\n'
            '/// ````\n'
            'pub fn marker() -> Unit {}\n'
        ),
        "guide/README.mbt.md": (
            '~~~~MoonBit\tCHECK\n'
            'test "markdown doctest" { assert_eq(@shared.value(), 42) }\n'
            '~~~~\n'
        ),
    }
    for module, name, opening, closing in BYTE_CASES:
        files[f"{module}/lib.mbt"] = byte_consumer(name, opening, closing)
    for name in INVENTORY:
        mod = f'name = "fixture/{name}"\nversion = "0.1.0"\npreferred_target = "native"\n'
        pkg = ""
        if name not in ("shared", "isolated"):
            mod += 'import { "fixture/shared@0.1.0", }\n'
            pkg = 'import { "fixture/shared", }\n'
        files[f"{name}/moon.mod"] = mod
        files[f"{name}/moon.pkg"] = pkg
    for relative, content in files.items():
        dest = root / relative
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(content, encoding="utf-8")


def run(label, argv, root, records, *, tests=False, plan=False):
    record = dict(label=label, argv=list(map(str, argv)), cwd=str(root))
    # Preserve raw output when a run times out or its evidence cannot be parsed.
    records.append(record)
    try:
        process, seconds = command(argv, root)
    except TimeoutExpired as error:
        # subprocess reports partial output as bytes even with text=True.
        def decode(output):
            return output.decode("utf-8", errors="replace") if isinstance(output, bytes) else output or ""

        record.update(exit=None, timeout_seconds=error.timeout,
                      stdout=decode(error.stdout), stderr=decode(error.stderr))
        raise
    record.update(exit=process.returncode, seconds=seconds,
                  stdout=process.stdout, stderr=process.stderr)
    if tests:
        record["tests"] = runner_result(process, seconds)
        evidence = record["tests"]
        print(
            f"{label}: exit={evidence['exit']}, total={evidence['total']}, "
            f"passed={evidence['passed']}, failed={evidence['failed']}", flush=True,
        )
        for failure in evidence["failure_tests"]:
            print(f"  {failure}", flush=True)
    else:
        print(f"{label}: exit={process.returncode}", flush=True)
    if plan:
        record["plan"] = json.loads(process.stdout)
    return record


def check_tests(record, total, failures, *, exit_code=None):
    evidence = record["tests"]
    assert evidence["total"] == total, record
    assert evidence["passed"] == total - len(failures), record
    assert evidence["failed"] == len(failures), record
    assert evidence["failure_tests"] == sorted(failures), record
    if exit_code is not None:
        assert record["exit"] == exit_code, record


def check_plan(record, strategy):
    plan = record["plan"]
    assert plan["strategy"] == strategy, plan
    assert plan["tests"] == (INVENTORY if strategy == "full" else SELECTED), plan
    assert plan["inventory"] == INVENTORY and not plan["issues"], plan
    assert plan["advisory"] is True and plan["mode"] == "moonbit", plan
    if strategy == "related":
        assert plan["affected"] == SELECTED and not plan["reasons"], plan
    else:
        assert "global-input-changed: moon.work" in plan["reasons"], plan


def check_inventory(outline, inventory):
    """Map the real runner's module labels to this fixture's member paths."""
    assert outline["exit"] == 0, outline
    labels = set(OUTLINE_ENTRY.findall(outline["stdout"]))
    assert labels, outline
    modules = {f"fixture/{name}": name for name in INVENTORY}
    unknown = sorted(labels - modules.keys())
    assert not unknown, ("unmapped runner packages", unknown, outline)
    actual = sorted(modules[label] for label in labels)
    assert actual == INVENTORY, ("unexpected runner inventory", actual)
    missing = sorted(set(actual) - set(inventory))
    assert not missing, ("runner packages missing from static inventory", missing)
    return dict(runner_packages=actual, static_inventory=inventory,
                missing=missing, conservative_extras=sorted(set(inventory) - set(actual)))


def audit(binary, root, evidence=None):
    if evidence is None:
        evidence = {}
    records = evidence.setdefault("runs", [])
    write_fixture(root)
    source = root / SHARED_SOURCE
    original = source.read_bytes()
    fixture_files = {str(path.relative_to(root)): path.read_bytes()
                     for path in root.rglob("*") if path.is_file()}
    evidence["fixture"] = dict(members=INVENTORY, selected=SELECTED,
                               expected_failures=EXPECTED_FAILURES,
                               sources={path: data.decode("utf-8")
                                        for path, data in sorted(fixture_files.items())})
    subset = [binary, "plan", "--file", SHARED_SOURCE, "--format", "json", "--run", root]
    full = [binary, "plan", "--file", "moon.work", "--file", SHARED_SOURCE,
            "--format", "json", "--run", root]
    toolchain = run("toolchain", ["moon", "version", "--all"], root, records)
    assert toolchain["exit"] == 0, toolchain
    clean_full = run("baseline moon test", ["moon", "test"], root, records, tests=True)
    check_tests(clean_full, len(INVENTORY), [], exit_code=0)
    outline = run("runner inventory", ["moon", "test", "--outline"], root, records)
    clean_selected = run("baseline MoonImpact", subset, root, records, tests=True, plan=True)
    check_tests(clean_selected, len(SELECTED), [], exit_code=0)
    check_plan(clean_selected, "related")
    evidence["inventory"] = check_inventory(outline, clean_selected["plan"]["inventory"])

    try:
        # Only the production return value changes; all test/manifest bytes stay fixed.
        assert original == b"pub fn value() -> Int { 42 }\n", original
        source.write_bytes(b"pub fn value() -> Int { 41 }\n")
        full_fault = run("fault with moon test", ["moon", "test"], root, records, tests=True)
        check_tests(full_fault, len(INVENTORY), EXPECTED_FAILURES)
        selected_fault = run("fault with MoonImpact", subset, root, records, tests=True, plan=True)
        check_tests(selected_fault, len(SELECTED), EXPECTED_FAILURES, exit_code=1)
        check_plan(selected_fault, "related")
        fallback_fault = run("fault with full fallback", full, root, records, tests=True, plan=True)
        check_tests(fallback_fault, len(INVENTORY), EXPECTED_FAILURES, exit_code=1)
        check_plan(fallback_fault, "full")
        for relative, data in fixture_files.items():
            if relative != SHARED_SOURCE:
                assert (root / relative).read_bytes() == data, relative
    finally:
        source.write_bytes(original)
        evidence["restored"] = all((root / path).read_bytes() == data
                                   for path, data in fixture_files.items())
        assert evidence["restored"], "fixture source bytes were not fully restored"

    restored_full = run("restored moon test", ["moon", "test"], root, records, tests=True)
    check_tests(restored_full, len(INVENTORY), [], exit_code=0)
    restored_selected = run("restored MoonImpact", subset, root, records, tests=True, plan=True)
    check_tests(restored_selected, len(SELECTED), [], exit_code=0)
    check_plan(restored_selected, "related")
    evidence["status"] = "passed"
    return evidence


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--report", type=Path, help="create a new JSON evidence file; never overwrite")
    args = parser.parse_args()
    binary = args.binary.resolve()
    if not binary.is_file() or not os.access(binary, os.X_OK):
        parser.error("--binary must name an existing executable")
    if shutil.which("moon") is None:
        parser.error("the MoonBit toolchain must be installed")
    if args.report and (args.report.exists() or args.report.is_symlink()):
        parser.error("--report must name a new file")
    report = dict(version=1, binary=str(binary),
                  binary_sha256=hashlib.sha256(binary.read_bytes()).hexdigest(),
                  status="running", restored=False, runs=[])
    try:
        with tempfile.TemporaryDirectory(prefix="moonimpact-moonbit-smoke-") as tmp:
            root = Path(tmp).resolve()
            assert root.parent == Path(tempfile.gettempdir()).resolve()
            assert root.name.startswith("moonimpact-moonbit-smoke-")
            audit(binary, root, report)
    except Exception as error:
        report["status"] = "failed"
        report["error"] = repr(error)
        raise
    finally:
        if args.report:
            with args.report.open("x", encoding="utf-8") as handle:
                handle.write(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    print("PASS: inline/byte/documentation inventories and selective/full gates match real MoonBit failures; restoration passes")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
