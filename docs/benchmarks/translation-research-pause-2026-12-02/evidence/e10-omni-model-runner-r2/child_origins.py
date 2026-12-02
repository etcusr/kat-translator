#!/usr/bin/env python3
"""Execute an unchanged helper and retain actual import origins; no ML patching."""
import argparse
import hashlib
import json
import os
import pathlib
import runpy
import sys
import traceback


def parse_invocation(argv):
    # argparse.REMAINDER consumes the separator. Validate its exact position in
    # the original wrapper argv, then pass the untouched helper tail onward.
    if len(argv) < 4 or argv[3] != "--" or "--" in argv[4:]:
        raise RuntimeError("Need one explicit helper argument separator after three positional arguments")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helper", type=pathlib.Path)
    parser.add_argument("helper_sha256")
    parser.add_argument("origins", type=pathlib.Path)
    args = parser.parse_args(argv[:3])
    helper_args = list(argv[4:])
    if "--execute" not in helper_args or "--ops-only" in helper_args:
        raise RuntimeError("This child is only for an explicitly admitted model phase")
    return args, helper_args


def main():
    args, helper_args = parse_invocation(sys.argv[1:])
    if args.helper.is_symlink() or hashlib.sha256(args.helper.read_bytes()).hexdigest() != args.helper_sha256:
        raise RuntimeError("Immutable helper pin changed")
    if args.origins.exists() or args.origins.parent.exists():
        raise RuntimeError("Child output must be fresh before helper starts")
    result = {
        "schema": "kat.omni.actual-imports.v1", "pid": os.getpid(),
        "helper": str(args.helper.resolve()), "helper_sha256": args.helper_sha256,
        "argv": [str(args.helper)] + helper_args,
        "python_executable": str(pathlib.Path(sys.executable).resolve()),
        "python_version": list(sys.version_info[:3]),
        "no_site": bool(sys.flags.no_site),
        "dont_write_bytecode": bool(sys.dont_write_bytecode),
        "scope": "Observe modules after unchanged helper; no model/worker monkeypatch",
        "status": "running",
    }
    sys.argv = result["argv"][:]
    try:
        runpy.run_path(str(args.helper), run_name="__main__")
        result["status"] = "completed"
    except BaseException as exc:
        result.update(status="failed", error_type=type(exc).__name__, error=str(exc),
                      traceback=traceback.format_exc())
        raise
    finally:
        prefixes = ("index_omni", "transformers", "torch", "safetensors", "librosa")
        origins = {}
        non_file_modules = {}
        for name, module in sorted(sys.modules.items()):
            if any(name == prefix or name.startswith(prefix + ".") for prefix in prefixes):
                path = vars(module).get("__file__") if hasattr(module, "__dict__") else None
                if isinstance(path, str) and path:
                    resolved = pathlib.Path(path).resolve()
                    if resolved.is_file():
                        origins[name] = str(resolved)
                    else:
                        non_file_modules[name] = path
        result["modules"] = origins
        result["non_file_module_attributes"] = non_file_modules
        result["sys_path"] = list(sys.path)
        args.origins.parent.mkdir(parents=True, exist_ok=True)
        args.origins.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
