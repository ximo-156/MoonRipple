#!/usr/bin/env python3
"""Exercise the MoonImpact gate with a real, dependency-free MoonBit workspace."""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import shutil
import tempfile

from impact_moonbit_corpus import command, runner_result

SHARED_SOURCE = "shared/lib.mbt"
SELECTED = ["app", "docs", "guide", "shared"]
INVENTORY = ["app", "docs", "guide", "isolated", "shared"]
FAILING_TESTS = ["cross-module inline", "comment doctest", "markdown doctest"]


def write_fixture(root):
    files = {
        "moon.work": f"members = {json.dumps(INVENTORY)}\n",
        SHARED_SOURCE: "pub fn value() -> Int { 42 }\n",
        # A passing upstream test makes the old under-selection look successful.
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
    for name in INVENTORY:
        mod = f'name = "fixture/{name}"\nversion = "0.1.0"\npreferred_target = "native"\n'
        pkg = ""
        if name in ("app", "docs", "guide"):
            mod += 'import { "fixture/shared@0.1.0", }\n'
            pkg = 'import { "fixture/shared", }\n'
        files[f"{name}/moon.mod"] = mod
        files[f"{name}/moon.pkg"] = pkg
    for relative, content in files.items():
        dest = root / relative
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(content, encoding="utf-8")


def run(label, argv, root):
    process, seconds = command(argv, root)
    evidence = runner_result(process, seconds)
    print(
        f"{label}: exit={evidence['exit']}, total={evidence['total']}, "
        f"passed={evidence['passed']}, failed={evidence['failed']}", flush=True,
    )
    for failure in evidence["failure_tests"]:
        print(f"  {failure}", flush=True)
    return process, evidence


def audit(binary, root):
    write_fixture(root)
    subset = [binary, "plan", "--file", SHARED_SOURCE, "--format", "json", "--run", root]
    _, full_clean = run("baseline moon test", ["moon", "test"], root)
    clean_plan, selected_clean = run("baseline MoonImpact", subset, root)

    # Inject a behavior change, not a compile error or a change to test code.
    (root / SHARED_SOURCE).write_text("pub fn value() -> Int { 41 }\n", encoding="utf-8")
    _, full_fault = run("fault with moon test", ["moon", "test"], root)
    fault_plan, selected_fault = run("fault with MoonImpact", subset, root)

    assert (full_clean["total"], full_clean["passed"]) == (5, 5), full_clean
    assert (full_fault["total"], full_fault["failed"]) == (5, 3), full_fault
    for name in FAILING_TESTS:
        assert any(f'"{name}"' in test for test in full_fault["failure_tests"]), full_fault
    assert selected_fault["exit"] == 1, selected_fault
    assert selected_fault["failure_tests"] == full_fault["failure_tests"], selected_fault
    assert (selected_clean["total"], selected_clean["passed"]) == (4, 4), selected_clean
    assert selected_fault["total"] == 4, selected_fault

    # Runner output goes to stderr; stdout remains a parseable advisory plan.
    for process in (clean_plan, fault_plan):
        plan = json.loads(process.stdout)
        assert plan["strategy"] == "related", plan
        assert plan["tests"] == SELECTED, plan
        assert plan["inventory"] == INVENTORY, plan
        assert plan["affected"] == SELECTED and not plan["issues"], plan
        assert plan["advisory"] is True, plan


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    args = parser.parse_args()
    binary = args.binary.resolve()
    if not binary.is_file() or not os.access(binary, os.X_OK):
        parser.error("--binary must name an existing executable")
    if shutil.which("moon") is None:
        parser.error("the MoonBit toolchain must be installed")

    with tempfile.TemporaryDirectory(prefix="moonimpact-moonbit-smoke-") as tmp:
        root = Path(tmp).resolve()
        assert root.parent == Path(tempfile.gettempdir()).resolve()
        assert root.name.startswith("moonimpact-moonbit-smoke-")
        audit(binary, root)
    print("PASS: selective MoonBit tests detect the same cross-module failures as the full suite")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
