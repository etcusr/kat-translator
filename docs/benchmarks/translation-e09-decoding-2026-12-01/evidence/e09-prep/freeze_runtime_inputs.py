#!/usr/bin/env python3
"""Root-only E09 runtime preflight. Reads/hashes existing runtimes; never builds or installs.
Do not run during another benchmark. Does not read models or quality/heldout content.
"""
import argparse
import json
from pathlib import Path
import sys

ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/"scripts/research/mac-index-runtime"))
from ct2_e09 import freeze_runtime_inputs

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-root",type=Path,required=True)
    args=parser.parse_args()
    print(json.dumps(freeze_runtime_inputs(args.output_root),ensure_ascii=False,indent=2))

if __name__=="__main__":main()
