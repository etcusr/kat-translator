#!/usr/bin/env python3
"""Pure argument-contract test. No child/main/helper/model module is imported or run."""
import argparse
import ast
import hashlib
import json
import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
FIXTURE_SHA = "eafe352f790d068e1dbe3883a4c3522df7ab3484dc807c9ca3cd3332fcbc6f28"
CHILD_SHA = "acd7f95dd864aab13406c6331f6a5f1a33f812256b7c49ea0c5df0a367d5bd83"

def main():
    raw = (HERE / "actual-r1-command.json").read_bytes()
    assert hashlib.sha256(raw).hexdigest() == FIXTURE_SHA
    fixture = json.loads(raw)
    argv = fixture["argv"][4:]
    assert fixture["argv"][1:3] == ["-S", "-B"]
    assert argv[3] == "--" and argv[4:] == fixture["helper_argv"][1:]
    old = argparse.ArgumentParser()
    old.add_argument("helper", type=pathlib.Path)
    old.add_argument("helper_sha256")
    old.add_argument("origins", type=pathlib.Path)
    old.add_argument("helper_args", nargs=argparse.REMAINDER)
    old_parsed = old.parse_args(argv)
    assert old_parsed.helper_args == argv[4:]
    assert old_parsed.helper_args[0] == "--environment"
    assert old_parsed.helper_args[0] != "--"  # Exact original guard failure.
    source = (HERE / "child_origins.py").read_bytes()
    assert hashlib.sha256(source).hexdigest() == CHILD_SHA
    tree = ast.parse(source.decode())
    nodes = [node for node in tree.body if isinstance(node, ast.FunctionDef) and node.name == "parse_invocation"]
    assert len(nodes) == 1
    isolated = ast.fix_missing_locations(ast.Module(body=nodes, type_ignores=[]))
    namespace = {"argparse": argparse, "pathlib": pathlib, "__doc__": "Pure argv test"}
    exec(compile(isolated, str(HERE / "child_origins.py"), "exec"), namespace)
    parse = namespace["parse_invocation"]
    cases = []
    for name, value in [("exact_failed_actual_minimal8_argv", argv),
                        ("same_contract_functional32", argv[:-1] + ["--all-cases", "--execute"])]:
        parsed, tail = parse(value)
        assert str(parsed.helper) == value[0]
        assert parsed.helper_sha256 == value[1]
        assert str(parsed.origins) == value[2]
        assert tail == value[4:]
        cases.append({"case": name, "accepted": True, "tail_byte_values_unchanged": True})
    malformed = [
        ("missing_separator", argv[:3] + argv[4:]),
        ("misplaced_separator", argv[:3] + ["unexpected", "--"] + argv[4:]),
        ("duplicate_separator", argv[:4] + ["--"] + argv[4:]),
        ("missing_wrapper_positionals", argv[:2]),
        ("empty_helper_tail", argv[:4]),
        ("missing_execute", argv[:4] + [v for v in argv[4:] if v != "--execute"]),
        ("ops_only_not_model_phase", argv + ["--ops-only"]),
    ]
    for name, value in malformed:
        try:
            parse(value)
        except RuntimeError as error:
            cases.append({"case": name, "rejected": True, "reason": str(error)})
        else:
            raise AssertionError("Malformed argv was accepted: " + name)
    forbidden = [name for name in sys.modules if name.split(".")[0] in
                 {"torch", "mlx", "transformers", "index_omni", "safetensors", "librosa"}]
    assert forbidden == []
    print(json.dumps({"schema": "kat.omni.argv-test.v1", "status": "pass", "cases": cases,
        "count": len(cases), "python_executable": sys.executable, "python_version": list(sys.version_info[:3]),
        "no_site": bool(sys.flags.no_site), "old_guard_reproduced": True,
        "actual_command_fixture_sha256": FIXTURE_SHA, "child_sha256": CHILD_SHA,
        "executed_scope": "AST-extracted pure parse_invocation only; no child main/helper/model imports",
        "ml_modules_imported": forbidden}, ensure_ascii=False, indent=2))

if __name__ == "__main__":
    main()
