#!/usr/bin/env python3
"""Pinned Hy-MT3-30B-A3B single-user no_think prompt; no model load or imports."""
import hashlib
from pathlib import Path

NAME = "hymt3-30b"
BASE_REPOSITORY = "tencent/Hy-MT3-30B-A3B"
BASE_REVISION = "e49cfa2853de9219845c81d3e96cb1010cacf133"
GGUF_REPOSITORY = "tencent/Hy-MT3-30B-A3B-GGUF"
GGUF_REVISION = "f42e8581c94e4d1b2259d6171fa199a7fae56edd"
GGUF_FILE = "Hy-MT3-30B-A3B-Q4_K_M.gguf"
GGUF_BYTES = 19502694048
GGUF_SHA256 = "6e301af0e6d374ff16953dd61665c53e2993ef0b439e2d5ee28f1b6f6570bfea"
TEMPLATE_SHA256 = "53e11a67caa40e918de4930d836829024973da39b357cec4f4bf5aa2da96717f"
LICENSE_SHA256 = "974b62424d5627567283a4808181293e3ea53894cea7e75341d8e9f5f1b874cc"
BOS = "<｜hy_begin▁of▁sentence｜>"
USER = "<｜hy_User｜>"
ASSISTANT = "<｜hy_Assistant｜>"
EOS = "<eos:6124c78e>"
REASONING = "<｜reasoning_mode｜>"
PREFIX = BOS + REASONING + "reasoning_effort:no_think" + USER
SUFFIX = ASSISTANT + "<think></think>"
INSTRUCTION = ("Translate the following text into {language}. Note that you should only "
               "output the translated result without any additional explanation:\n\n")
TARGET_NAMES = {"en": "English", "ru": "Russian"}
TOKEN_IDS = {120000: BOS, 120006: USER, 120007: ASSISTANT, 120025: EOS,
             120029: "<think>", 120030: "</think>", 120044: REASONING}
BUDGETS = {"product2048": [2048, 1536, 0], "readme4096": [8192, 4096, 4096]}

def verify_model_file(path, *, hash_content=False):
    path = Path(path)
    if not path.is_file() or path.stat().st_size != GGUF_BYTES:
        raise ValueError("Hy30 model size differs from the pinned Q4_K_M")
    result = dict(path=str(path.resolve()), bytes=path.stat().st_size, sha256_expected=GGUF_SHA256,
                  full_sha_verified=False)
    if hash_content:
        digest = hashlib.sha256()
        with path.open("rb") as stream:
            for block in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(block)
        result["sha256_actual"] = digest.hexdigest()
        if result["sha256_actual"] != GGUF_SHA256:
            raise ValueError("Hy30 model SHA256 differs from pinned Q4_K_M")
        result["full_sha_verified"] = True
    return result

def prompt_parts(target, text, profile=NAME):
    if profile != NAME:
        raise ValueError("Wrong Hy30 prompt profile: " + profile)
    if target not in TARGET_NAMES or not isinstance(text, str):
        raise ValueError("Unsupported target or invalid source")
    return PREFIX, INSTRUCTION.format(language=TARGET_NAMES[target]) + text, SUFFIX

def prompt_metadata(profile=NAME):
    if profile != NAME:
        raise ValueError("Wrong Hy30 metadata profile: " + profile)
    return dict(name=NAME, repository=BASE_REPOSITORY, revision=BASE_REVISION,
                chat_template_sha256=TEMPLATE_SHA256,
                template_url=f"https://huggingface.co/{BASE_REPOSITORY}/resolve/{BASE_REVISION}/chat_template.jinja",
                license="Apache-2.0", license_sha256=LICENSE_SHA256,
                instruction=INSTRUCTION, target_names=TARGET_NAMES, prefix=PREFIX, suffix=SUFFIX,
                expected_token_ids=TOKEN_IDS, expected_eos=EOS, hf_eos_ids=[120025],
                source_controls=False, prefix_suffix_controls=True,
                bos_policy="One explicit BOS; native add_special=False",
                eos_policy="No EOS in prompt; native EOG and exact HF120025 are separate profiles",
                reasoning_effort="no_think", tools=False, custom_system=False,
                template_scope="Exactly one plain user message; no tools/history/custom system",
                token_id_status="Pinned added_tokens_decoder; actual GGUF check required",
                special_flags={"reasoning_mode": False, "think_begin": False, "think_end": False},
                output_policy="Strict UTF-8; raw_output retained by shared bench",
                first_token_origin="Native prefill clock; not a callback or TTFA",
                profile_script_sha256=hashlib.sha256(Path(__file__).read_bytes()).hexdigest())

def install_on_bench(bench):
    """Modify only the imported bench module in this process."""
    if NAME not in bench.HY_PROFILES:
        bench.HY_PROFILES = (*bench.HY_PROFILES, NAME)
    old_parts, old_metadata = bench.prompt_parts, bench.prompt_metadata
    bench.prompt_parts = lambda target, text, profile="index": (
        prompt_parts(target, text, profile) if profile == NAME else old_parts(target, text, profile))
    bench.prompt_metadata = lambda profile: (
        prompt_metadata(profile) if profile == NAME else old_metadata(profile))
