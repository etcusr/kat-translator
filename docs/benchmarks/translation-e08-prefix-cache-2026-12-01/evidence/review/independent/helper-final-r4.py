#!/usr/bin/env python3
"""E08 isolated exact prefix-state cache prototype. Root alone executes MLX work."""
import argparse
from collections import OrderedDict
from contextlib import contextmanager
import copy
from dataclasses import asdict, dataclass
import hashlib
import importlib.metadata
import json
import math
import os
import uuid
from pathlib import Path
import platform
import statistics
import subprocess
import sys
import time

import mlx_prefix_profile as profile
from bench import ROOT, SUFFIX, imported_runtime, prefix
from opus_bench import Metrics

PROFILE_SHA = "6050aafedc2ba557770c52e79ce44c380cb4181683b244019e75813a401c26cf"
MAX_BYTES = 256 * 1024 * 1024
MAX_ENTRIES = 4
CACHE_CLASSES = {"KVCache", "ArraysCache", "CacheList"}


def require(value, message):
    if not value:
        raise RuntimeError(message)


def state_arrays(mx, value):
    """All arrays, including metadata/conv/recurrent fields, with no silent skip."""
    found = []
    def visit(x):
        if isinstance(x, mx.array):
            found.append(x)
        elif isinstance(x, dict):
            for k, v in x.items():
                require(isinstance(k, (str, int)), "Unsupported state dictionary key")
                visit(v)
        elif isinstance(x, (list, tuple)):
            for v in x:
                visit(v)
        elif x is None or isinstance(x, (str, bool, int, float)):
            return
        else:
            require(type(x).__name__ in CACHE_CLASSES and
                    type(x).__module__ == "mlx_lm.models.cache",
                    "Unsupported cache object: " + type(x).__module__ + "." + type(x).__name__)
            visit(vars(x))
    visit(value)
    return list({id(a): a for a in found}.values())


def sidecar_tree(sidecar):
    return dict(boundary_tokens=sidecar.boundary_tokens,
                mtp_cache=sidecar.mtp_cache, pending_hidden=sidecar.pending_hidden)


def materialize(mx, value, stream):
    arrays = state_arrays(mx, value)
    if arrays:
        mx.eval(*arrays)
    mx.synchronize(stream)
    return sum(int(a.nbytes) for a in arrays)


def detached(mx, value, stream):
    before = state_arrays(mx, value)
    result = copy.deepcopy(value)
    after = state_arrays(mx, result)
    require(not ({id(x) for x in before} & {id(x) for x in after}), "Clone retains array object aliases")
    materialize(mx, result, stream)
    return result


def fingerprint(mx, value):
    """Functional-only exact bytes, including bfloat16 via a uint8 bit view."""
    import numpy as np
    def encode(x):
        if isinstance(x, mx.array):
            raw = np.asarray(mx.contiguous(x).view(mx.uint8)).tobytes()
            return dict(array=True, shape=list(x.shape), dtype=str(x.dtype),
                        bytes=len(raw), sha256=hashlib.sha256(raw).hexdigest())
        if isinstance(x, dict):
            return {str(k): encode(v) for k, v in sorted(x.items(), key=lambda y: str(y[0]))}
        if isinstance(x, (list, tuple)):
            return dict(container=type(x).__name__, values=[encode(v) for v in x])
        if x is None or isinstance(x, (str, bool, int, float)):
            return x
        require(type(x).__name__ in CACHE_CLASSES, "Unsupported fingerprint object")
        return dict(cache_type=type(x).__name__, attributes=encode(vars(x)))
    structure = encode(value)
    return dict(sha256=profile.digest_json(structure), structure=structure)


def validate_backbone(cache, count):
    require(bool(cache), "Empty backbone")
    kinds = []
    attention = recurrent = 0
    for entry in cache:
        kind = type(entry).__name__
        for name in ("_speculation","_omlx_gdn_pending"):
            require(getattr(entry,name,None) is None,"Live class-level speculative state: "+name)
        kinds.append(kind)
        if kind == "KVCache":
            require(set(vars(entry)) == {"keys", "values", "offset"}, "Unknown KV state attributes")
            require(entry.offset == count and entry.keys is not None and entry.values is not None,
                    "Backbone attention offset mismatch")
            require(entry.keys.shape[2] == count and entry.values.shape[2] == count,
                    "Backbone includes tokens past the prefix")
            attention += 1
        elif kind == "ArraysCache":
            require(set(vars(entry)) == {"cache", "left_padding", "lengths"},
                    "Unknown recurrent state/rollback attributes")
            require(entry.left_padding is None and entry.lengths is None,
                    "Only unpadded singleton recurrent boundaries are supported")
            require(len(entry.cache) == 2 and all(x is not None for x in entry.cache),
                    "Missing conv/recurrent state")
            require(all(x.shape[0] == 1 for x in entry.cache), "Non-singleton recurrent state")
            recurrent += 1
        else:
            raise RuntimeError("Unsupported backbone class: " + kind)
    require(attention > 0 and recurrent > 0, "Expected hybrid attention/conv/recurrent backbone")
    return dict(layer_types=kinds, attention_layers=attention, recurrent_layers=recurrent,
                attention_offset=count, all_recurrent_pairs_present=True)


@dataclass
class Entry:
    key: str
    payload: dict
    prefix_ids: tuple
    backbone: list
    sidecar: object
    bytes: int

    def tree(self):
        return dict(backbone=self.backbone, head=sidecar_tree(self.sidecar))


class Store:
    def __init__(self):
        self.entries = OrderedDict()
        self.events = []
        self.requests = 0
        self.hits = self.misses = self.evictions = 0

    @property
    def bytes(self):
        return sum(x.bytes for x in self.entries.values())

    def clear(self, reason):
        self.events.append(dict(kind="clear", reason=reason, entries=len(self.entries), bytes=self.bytes))
        self.entries.clear()

    def lookup(self, key, payload, tokens):
        entry = self.entries.get(key)
        reason = "absent"
        if entry is not None:
            try:
                require(entry.key == key and entry.payload == payload, "identity_mismatch")
                require(entry.prefix_ids == tuple(tokens), "prefix_ids_mismatch")
                validate_backbone(entry.backbone, len(tokens))
                require(entry.sidecar is not None and entry.sidecar.boundary_tokens == len(tokens),
                        "missing_or_stale_head")
                require(entry.sidecar.pending_hidden is not None, "missing_pending_hidden")
                self.entries.move_to_end(key)
                self.hits += 1
                return entry, None
            except (RuntimeError, AttributeError) as error:
                reason = str(error)
                del self.entries[key]
                self.events.append(dict(kind="reject", key=key, reason=reason))
        self.misses += 1
        return None, reason

    def commit(self, entry):
        require(entry.bytes > 0 and entry.bytes <= MAX_BYTES, "Snapshot exceeds bounded store")
        self.entries.pop(entry.key, None)
        while self.entries and (len(self.entries) >= MAX_ENTRIES or self.bytes + entry.bytes > MAX_BYTES):
            old_key, old = self.entries.popitem(last=False)
            self.evictions += 1
            self.events.append(dict(kind="evict", key=old_key, bytes=old.bytes))
        self.entries[entry.key] = entry
        self.events.append(dict(kind="commit", key=entry.key, bytes=entry.bytes, total_bytes=self.bytes))


class SidecarAdapter:
    """Existing opaque sidecar protocol, tied to one exact backbone entry/key."""
    def __init__(self, key, prefix_ids, entry=None):
        self.key = key
        self.prefix_ids = tuple(prefix_ids)
        self.boundary = len(prefix_ids)
        self.block_size = 0 if entry is not None else self.boundary
        self.entry = entry
        self.pending = None
        self.store_calls = self.restore_calls = 0

    def matches(self, tokens, boundary, extra_keys, key_start, key_ranges):
        return (boundary == self.boundary and tuple(tokens[:boundary]) == self.prefix_ids
                and extra_keys == (self.key,) and key_start is None and key_ranges is None)

    def store_mtp_prefix_snapshot(self, tokens, boundary_tokens, snapshot, *,
                                  extra_keys=None, extra_key_token_start=None, extra_key_ranges=None):
        if self.entry is not None or not self.matches(tokens, boundary_tokens, extra_keys, extra_key_token_start, extra_key_ranges):
            return False
        if self.pending is None:
            self.pending = snapshot
            self.store_calls += 1
        return True

    def restore_mtp_prefix_snapshot(self, tokens, boundary_tokens, *,
                                    extra_keys=None, extra_key_token_start=None, extra_key_ranges=None):
        if self.entry is None or not self.matches(tokens, boundary_tokens, extra_keys,
                                                  extra_key_token_start, extra_key_ranges):
            return None
        self.restore_calls += 1
        return self.entry.sidecar


@contextmanager
def scoped_prefill(priming):
    from mlx_lm.generate import PromptProcessingBatch
    original = PromptProcessingBatch.prompt
    require(not getattr(original, "_kat_e08_scope", False), "Nested research prompt wrapper")
    def wrapped(batch, tokens):
        with priming.prefill_scope(batch.model, batch.uids, tokens, batch.prompt_cache):
            return original(batch, tokens)
    wrapped._kat_e08_scope = True
    PromptProcessingBatch.prompt = wrapped
    try:
        yield
    finally:
        PromptProcessingBatch.prompt = original


def prepare(engine, case, allow_limit=False):
    profile.set_glossary(engine, case)
    original = prefix(case["target"])
    effective = engine._prefix(original, case["text"])
    pre = engine.tokenizer.encode(effective, add_special_tokens=False)
    full = engine.tokenizer.encode(effective + case["text"] + SUFFIX, add_special_tokens=False)
    require(full[:len(pre)] == pre and 1 < len(pre) < 512 and len(full) > len(pre)+1, "Invalid exact prefix")
    require(allow_limit or len(full) <= 1536, "Normal fixture exceeds input limit")
    return dict(**case, original_prefix=original, effective_prefix=effective,
                prefix_token_ids=pre, full_token_ids=full, prefix_tokens=len(pre),
                prompt_tokens=len(full), full_token_sha256=profile.digest_json(full))


def exact_key(identity, spec):
    payload = dict(identity=identity, target=spec["target"], original_template=spec["original_prefix"],
                   effective_prefix=spec["effective_prefix"], suffix=SUFFIX,
                   declared_glossary=spec["glossary"], prefix_ids=spec["prefix_token_ids"])
    return profile.digest_json(payload), payload


class Runner:
    def __init__(self, engine, identity):
        from omlx.patches.mlx_lm_mtp import prompt_priming
        self.engine, self.priming = engine, prompt_priming
        self.identity = copy.deepcopy(identity)
        self.identity.update(engine_epoch=uuid.uuid4().hex,
                             eos_token_ids=list(map(int, engine.tokenizer.eos_token_ids)),
                             environment={k:v for k,v in os.environ.items() if k.startswith(("OMLX_","MLX_"))},
                             generation_policy=dict(input_limit=1536,context_limit=2048,prefill_step_size=512,
                                                    sampler="greedy BatchGenerator default",mtp_depth=2,
                                                    prefill_batch_size=1,completion_batch_size=1))
        self.owner_host = prompt_priming._eligible_host(engine.model)
        require(self.owner_host is not None,"MTP owner host is unavailable")
        self.owner_attr = prompt_priming._OWNED_ATTR
        self.had_owner = hasattr(self.owner_host,self.owner_attr)
        self.original_owner = getattr(self.owner_host,self.owner_attr,None)
        if self.original_owner is not None:
            require(not self.original_owner.requests and not self.original_owner.uids,"Engine already owns live priming work")
        self.store = Store()
        self.sequence = 0

    def clear_owned(self):
        self.priming.clear_owned(self.engine.model)
        self.priming.drop_ctx(self.engine.model)
        if self.had_owner:
            setattr(self.owner_host,self.owner_attr,self.original_owner)
        elif hasattr(self.owner_host,self.owner_attr):
            delattr(self.owner_host,self.owner_attr)

    def release(self, reason):
        """Drop strong model-host references before Engine.close/unload."""
        self.store.clear(reason)
        self.clear_owned()
        self.owner_host = None
        self.original_owner = None

    def worker(self, spec):
        self.clear_owned()
        from mlx_lm.generate import PromptProcessingBatch
        require(not getattr(PromptProcessingBatch.prompt, "_kat_e08_scope", False), "Shipping worker sees research wrapper")
        try:
            return dict(profile.run_shipping(self.engine, spec), cache_hit=False, variant="shipping")
        finally:
            self.clear_owned()

    def full(self, spec):
        self.clear_owned()
        try:
            return dict(profile.run_profile(self.engine, spec, "full"), variant="full_token_control")
        finally:
            self.clear_owned()

    def run(self, spec, mode="cache", diagnostic=False, cancel_phase=None, output_limit=None, cancelled_callback=lambda: False):
        """Cold segmented B or warm C; every serving cost remains inside total."""
        from mlx_lm.generate import BatchGenerator, PromptProcessingBatch
        mx, priming, engine = self.engine.mx, self.priming, self.engine
        self.clear_owned()
        require({k:v for k,v in os.environ.items() if k.startswith(("OMLX_","MLX_"))}==self.identity["environment"],
                "Relevant environment changed during this Engine lifetime")
        profile.set_glossary(engine, spec)
        mx.synchronize()
        start = time.perf_counter()
        count = engine.count(spec["original_prefix"], spec["text"], SUFFIX)
        counted = time.perf_counter()
        tokens = engine.tokenizer.encode(engine._prefix(spec["original_prefix"], spec["text"]) + spec["text"] + SUFFIX,
                                         add_special_tokens=False)
        require(tokens == spec["full_token_ids"] and count == len(tokens), "Frozen full input changed")
        base = dict(prompt_tokens=count, prefix_tokens=spec["prefix_tokens"], full_token_sha256=spec["full_token_sha256"],
                    variant=mode, cache_hit=False, restored_prefix_tokens=0, source_text=spec["text"])
        pre_cancelled = cancel_phase == "pre" or cancelled_callback()
        if pre_cancelled or count > 1536:
            code = 2 if pre_cancelled else 1
            end = time.perf_counter()
            return dict(base, code=code, output="", raw_output="", output_token_ids=[], emitted_token_ids=[],
                        count_seconds=counted-start, run_seconds=end-counted, total_seconds=end-start,
                        first_token_seconds=-1., first_useful_seconds=None, cache_lookup_performed=False,
                        cancellation_phase="pre" if code==2 else None, input_limit_rejected=count>1536)
        key_start = time.perf_counter()
        key, payload = exact_key(self.identity, spec)
        entry, miss_reason = self.store.lookup(key, payload, spec["prefix_token_ids"]) if mode=="cache" else (None,"forced_cold")
        lookup_done = time.perf_counter()
        self.sequence += 1
        request = "e08-" + str(self.sequence)
        gen = None
        uid = None
        pending_entry = None
        pending_fingerprint = entry_fingerprint = None
        fingerprint_evidence = {}
        phases = dict(key_lookup_seconds=lookup_done-key_start, clone_restore_seconds=0., capture_seconds=0.)
        emitted, output_ids = [], []
        finish = None
        first = -1.
        useful = None
        partials = 0
        last_partial = ""
        mtp = False
        head_history_primed = False
        cancelled = False
        observed_cancel = None
        proof = {}
        adapter = None
        original_prompt = PromptProcessingBatch.prompt
        try:
            with scoped_prefill(priming):
                gen = BatchGenerator(engine.model, max_tokens=output_limit or 2048-count,
                                     stop_tokens=[[int(x)] for x in engine.tokenizer.eos_token_ids],
                                     completion_batch_size=1, prefill_batch_size=1, prefill_step_size=512)
                restore_start = time.perf_counter()
                adapter = SidecarAdapter(key, spec["prefix_token_ids"], entry)
                cloned = None
                if entry is not None:
                    if diagnostic:
                        entry_fingerprint = fingerprint(mx, entry.tree())
                    cloned = detached(mx, entry.backbone, gen.stream)
                    validate_backbone(cloned, spec["prefix_tokens"])
                restored = priming.prepare_prefix_context(
                    engine.model, request_id=request, prompt_tokens=tokens,
                    cached_tokens=spec["prefix_tokens"] if entry is not None else 0,
                    prefix_cache=adapter, extra_keys=(key,))
                if entry is not None and not restored:
                    # Explicit uncached miss; do not silently run an unprimed warm path.
                    miss_reason = "head_restore_failed"
                    self.store.entries.pop(key, None)
                    self.store.events.append(dict(kind="reject", key=key, reason=miss_reason))
                    entry = cloned = None
                    priming.release_request(engine.model, request)
                    adapter = SidecarAdapter(key, spec["prefix_token_ids"])
                    priming.prepare_prefix_context(engine.model, request_id=request, prompt_tokens=tokens,
                                                   cached_tokens=0, prefix_cache=adapter, extra_keys=(key,))
                host, owned = priming._owned(engine.model)
                require(owned is not None and request in owned.requests, "Request priming ownership missing")
                ctx, plan = owned.requests[request]
                if entry is not None:
                    require(ctx is not None and ctx.valid and ctx.expected_offset==spec["prefix_tokens"]
                            and ctx.folded==spec["prefix_tokens"]-1 and ctx.folded_this_request==0
                            and ctx.deferred_pairs is None and ctx.pending_hidden is not None, "Invalid restored MTP frontier")
                    materialize(mx, [cloned, ctx.mtp_cache, ctx.pending_hidden], gen.stream)
                    if diagnostic:
                        restored_backbone=fingerprint(mx,cloned);stored_backbone=fingerprint(mx,entry.backbone)
                        restored_head=fingerprint(mx,[ctx.mtp_cache,ctx.pending_hidden])
                        stored_head=fingerprint(mx,[entry.sidecar.mtp_cache,entry.sidecar.pending_hidden])
                        require(restored_backbone==stored_backbone,"Backbone restore changed exact state")
                        require(restored_head==stored_head,"MTP restore changed exact state")
                        fingerprint_evidence.update(backbone_stored=stored_backbone,backbone_restored=restored_backbone,
                                                    head_stored=stored_head,head_restored=restored_head)
                    uid = gen.insert_segments([[tokens[spec["prefix_tokens"]:]]],
                                              caches=[cloned], all_tokens=[list(spec["prefix_token_ids"])])[0]
                    proof = dict(restored_prefix_tokens=spec["prefix_tokens"], head_offset=ctx.folded,
                                 expected_offset=ctx.expected_offset, pending_hidden_shape=list(ctx.pending_hidden.shape),
                                 sidecar_restore_calls=adapter.restore_calls, backbone=validate_backbone(cloned,spec["prefix_tokens"]))
                else:
                    uid = gen.insert_segments([[tokens[:spec["prefix_tokens"]], tokens[spec["prefix_tokens"]:]]])[0]
                priming.bind_uid(engine.model, request, uid)
                require(uid in owned.uids and request not in owned.requests, "UID transfer failed")
                phases["clone_restore_seconds"] = time.perf_counter()-restore_start
                step = 0
                while finish is None:
                    if cancelled_callback():
                        cancelled=True;observed_cancel="between_scheduler_steps";break
                    if time.perf_counter()-counted > 180:
                        raise TimeoutError("Research request exceeded 180s")
                    prompt_responses, responses = gen.next()
                    batch = gen._generation_batch
                    mtp = mtp or any(getattr(batch,x,None) is not None for x in ("_omlx_mtp_state","_omlx_mtp_batch_state"))
                    active_state=getattr(batch,"_omlx_mtp_state",None)
                    head_history_primed=head_history_primed or bool(getattr(active_state,"head_history_primed",False))
                    if step == 0:
                        mx.synchronize(gen.stream)
                        if entry is None:
                            capture_start = time.perf_counter()
                            require(len(prompt_responses)==1 and not responses and
                                    prompt_responses[0].progress[0]==spec["prefix_tokens"] and
                                    prompt_responses[0].end_of_segment and not prompt_responses[0].end_of_prompt,
                                    "Cold prefix boundary is not exact")
                            record = owned.uids.get(uid)
                            ctx = record[0] if record is not None else None
                            require(ctx is not None and ctx.valid and ctx.expected_offset==spec["prefix_tokens"]
                                    and ctx.folded==spec["prefix_tokens"]-1 and ctx.folded_this_request==spec["prefix_tokens"]-1
                                    and ctx.deferred_pairs is None, "Cold MTP boundary invalid")
                            # extract() canonicalizes batch metadata; admit only a singleton with no padding.
                            require(gen._prompt_batch.uids==[uid],"Non-singleton prefix extraction")
                            source_padding=[]
                            for live in gen._prompt_batch.prompt_cache:
                                if type(live).__name__=="ArraysCache":
                                    require(set(vars(live))=={"cache","left_padding","lengths"},
                                            "Unknown live recurrent metadata/rollback attributes")
                                    padding=None if live.left_padding is None else list(live.left_padding.tolist())
                                    require(live.lengths is None and (padding is None or all(x<=0 for x in padding)),
                                            "Recurrent batch has active padding/length metadata")
                                    source_padding.append(dict(left_padding=padding,lengths=None,
                                                               extraction="canonical None for inactive nonpositive mask"))
                                elif type(live).__name__=="BatchKVCache":
                                    require(live._right_padding is None and list(live.left_padding.tolist())==[0]
                                            and list(live.offset.tolist())==[spec["prefix_tokens"]],
                                            "Attention batch offset/padding mismatch")
                                else:
                                    raise RuntimeError("Unknown live batch cache class: "+type(live).__name__)
                                for name in ("_speculation","_omlx_gdn_pending"):
                                    require(getattr(live,name,None) is None,"Class-level speculative boundary state: "+name)
                                for name,value in vars(live).items():
                                    require(not (("rollback" in name or "stash" in name) and value is not None),
                                            "Live speculative state at prefix boundary: "+name)
                            require(not responses and not gen._generation_batch.uids,"Decode already active at snapshot boundary")
                            trunk, cached_tokens = gen.extract_cache([uid])[uid]
                            require(cached_tokens==spec["prefix_token_ids"], "Extracted cache token history exceeds prefix")
                            trunk = detached(mx,trunk,gen.stream)
                            backbone_proof = validate_backbone(trunk,spec["prefix_tokens"])
                            priming._publish_boundary_candidate(ctx)
                            require(adapter.pending is not None and adapter.pending.boundary_tokens==spec["prefix_tokens"],
                                    "Exact prefix sidecar was not captured")
                            head = copy.deepcopy(adapter.pending)
                            size = materialize(mx,[trunk,head.mtp_cache,head.pending_hidden],gen.stream)
                            pending_entry = Entry(key,copy.deepcopy(payload),tuple(spec["prefix_token_ids"]),trunk,head,size)
                            if diagnostic:
                                pending_fingerprint = fingerprint(mx,pending_entry.tree())
                            proof = dict(captured_prefix_tokens=spec["prefix_tokens"], head_offset=ctx.folded,
                                         expected_offset=ctx.expected_offset, pending_hidden_shape=list(ctx.pending_hidden.shape),
                                         sidecar_store_calls=adapter.store_calls,backbone=backbone_proof,source_recurrent_padding=source_padding)
                            phases["capture_seconds"] = time.perf_counter()-capture_start
                        if cancel_phase=="prefill":
                            cancelled=True;observed_cancel="after_observed_prefill_return";break
                    for response in responses:
                        if first < 0:
                            first=time.perf_counter()-counted
                        token=int(response.token);emitted.append(token)
                        if token not in engine.tokenizer.eos_token_ids:output_ids.append(token)
                        if response.finish_reason:finish=response.finish_reason
                    current=engine.tokenizer.decode(output_ids).strip()
                    if current and not current.endswith("\ufffd") and current!=last_partial:
                        if useful is None:useful=time.perf_counter()-counted
                        partials+=1;last_partial=current
                    if cancel_phase=="decode" and responses and mtp:
                        cancelled=True;observed_cancel="after_observed_mtp_decode_token";break
                    step+=1
                mx.synchronize(gen.stream)
                if cancelled_callback() or cancel_phase=="postdecode":
                    cancelled=True;observed_cancel="after_final_fence_before_store"
                raw=engine.tokenizer.decode(output_ids)
                code=2 if cancelled else (0 if finish=="stop" and raw.strip() else 1 if finish!="stop" else -1)
                require(cancel_phase not in ("prefill","decode") or cancelled,"Requested cancellation phase was not observed")
                if diagnostic:
                    if pending_entry is not None:
                        after=fingerprint(mx,pending_entry.tree())
                        require(after==pending_fingerprint,"Cold snapshot mutated during suffix/decode")
                        fingerprint_evidence.update(cold_snapshot_before=pending_fingerprint,cold_snapshot_after=after)
                    if entry is not None:
                        after=fingerprint(mx,entry.tree())
                        require(after==entry_fingerprint,"Stored snapshot mutated during restore/decode")
                        fingerprint_evidence.update(warm_entry_before=entry_fingerprint,warm_entry_after=after)
                if cancelled_callback():
                    code=2;cancelled=True;observed_cancel="before_atomic_store_commit"
                if code==0:
                    require(mtp and head_history_primed,"MTP activation silently lost primed head history")
                if code==0 and pending_entry is not None:
                    self.store.commit(pending_entry)
                counters=asdict(gen._counters)
                require(counters["prompt_tokens"]==count-1-(spec["prefix_tokens"] if entry is not None else 0)
                        or code!=0,"Actual reused prompt-token count mismatch")
        finally:
            try:
                if gen is not None:
                    try:
                        mx.synchronize(gen.stream)
                    finally:
                        gen.close()
            finally:
                try:
                    priming.release_request(engine.model,request)
                    host,owned=priming._owned(engine.model)
                    cleanup=dict(requests=len(owned.requests) if owned else 0,uids=len(owned.uids) if owned else 0)
                    host_slot_empty=priming._find_ctx(engine.model) is None and priming._find_plan(engine.model) is None
                finally:
                    self.clear_owned()
                require(PromptProcessingBatch.prompt is original_prompt,"Research prompt wrapper leaked")
                require((getattr(self.owner_host,self.owner_attr,None) is self.original_owner) if self.had_owner else
                        not hasattr(self.owner_host,self.owner_attr),"Research owner attribute leaked into shipping worker")
                require(cleanup==dict(requests=0,uids=0) and host_slot_empty,"Request/UID/host-slot state leaked")
        end=time.perf_counter()
        successful=code==0
        return dict(base,code=code,output=raw.strip() if successful else "",raw_output=raw if successful else "",
                    output_token_ids=output_ids if successful else [],emitted_token_ids=emitted if successful else [],
                    observed_tokens_before_non_success=0 if successful else len(output_ids),
                    observed_raw_output_before_non_success=None if successful else raw,
                    observed_output_token_ids_before_non_success=[] if successful else output_ids,
                    observed_emitted_token_ids_before_non_success=[] if successful else emitted,
                    output_sha256=hashlib.sha256((raw.strip() if successful else "").encode()).hexdigest(),
                    raw_output_sha256=hashlib.sha256((raw if successful else "").encode()).hexdigest(),
                    finish_reason=finish,count_seconds=counted-start,run_seconds=end-counted,total_seconds=end-start,
                    first_token_seconds=first if successful else -1.,first_useful_seconds=useful,partial_count=partials,
                    cache_hit=entry is not None,cache_lookup_performed=True,cache_miss_reason=miss_reason,
                    restored_prefix_tokens=spec["prefix_tokens"] if entry is not None else 0,
                    cache_key=key,cache_key_payload=payload,stored_bytes=self.store.bytes,stored_entries=len(self.store.entries),
                    phase_seconds=phases,state_proof=proof,counters=counters,mtp_active_observed=mtp,head_history_primed_observed=head_history_primed,
                    cleanup=cleanup,host_slot_empty=host_slot_empty,wrapper_restored=True,original_owner_restored=True,cancellation_phase=observed_cancel,
                    diagnostic_fingerprints=diagnostic,immutable_snapshot_verified=bool(fingerprint_evidence),
                    state_fingerprints=fingerprint_evidence,
                    scope="research full coupled-state prefix cache; functional fingerprints are not timed-series work")


def extra_cases():
    return [
        dict(id="cache-new-en-ru-other-source",source="en",target="ru",glossary=[],
             text="The green notebook stays on the shelf. Bring only the empty box tomorrow morning."),
        dict(id="cache-new-ru-en-other-source",source="ru",target="en",glossary=[],
             text="Поставьте зелёную коробку у двери. Не переносите её на склад до прихода инженера."),
        dict(profile.CASES[3],id="cache-new-ru-en-changed-terms",
             glossary=[dict(source="насос",target="circulation pump",aliases=["насос","насоса"]),
                       dict(source="давление",target="pressure reading",aliases=["давление"])]),
        dict(profile.CASES[3],id="cache-new-ru-en-unmatched-terms",
             text="Зелёная коробка останется на столе до утра."),
    ]


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ("model","runtime","metrics","profile-dir","output-dir"):
        parser.add_argument("--"+name,type=Path,required=True)
    parser.add_argument("--mode",choices=("smoke","series"),required=True)
    parser.add_argument("--smoke-receipt",type=Path)
    args=parser.parse_args()
    require(platform.system()=="Darwin" and platform.machine()=="arm64" and
            subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max",
            "Only designated Apple M1 Max is supported")
    out=args.output_dir.resolve()
    require(out.is_relative_to(ROOT/".build"),"Fresh project .build output required")
    out.mkdir(parents=True,exist_ok=False)
    profile_meta=next(json.loads(x) for x in (args.profile_dir/"results.jsonl").read_text().splitlines()
                      if json.loads(x)["type"]=="metadata")
    profile_summary=json.loads((args.profile_dir/"summary.json").read_text())
    require(any(x["status"]=="prefix_profile_justifies_further_investigation_not_cache_acceptance"
                for x in profile_summary["conditional_gate_by_case"]),"No admitted prefix-cost gate")
    require(profile.sha256(Path(profile.__file__))==PROFILE_SHA,"Pinned profile helper changed")
    this_pin=profile.artifact(Path(__file__))
    if args.mode=="series":
        require(args.smoke_receipt is not None,"Series requires a completed functional smoke")
        smoke=json.loads(args.smoke_receipt.read_text())
        require(smoke["status"]=="PASS" and smoke["helper_sha256"]==this_pin["sha256"],"Smoke/source gate failed")
    worker_dir=ROOT/"shared/native/IndexMLX"
    sys.path[:0]=[str(worker_dir),str(args.runtime.resolve())]
    manifest=profile_meta["accepted_manifest"]
    runtime_files,runtime_verification=profile.verify_runtime_inventory(args.runtime,manifest)
    profile.write_json(out/"runtime-inventory.json",runtime_files)
    # Exact current model data is reverified before load; never timed as cold storage.
    for item in profile_meta["source_artifacts"]:
        require(profile.artifact(Path(item["path"]))["sha256"]==item["sha256"],"Profile source/runtime input changed")
    require(profile.artifact(args.metrics)["sha256"]==profile_meta["metrics_artifact"]["sha256"],"Metrics input changed")
    for item in profile_meta["model_artifacts"]:
        require((args.model/item["relative_path"]).resolve()==Path(item["path"]).resolve(),"Model root differs from admitted profile")
        require(profile.artifact(Path(item["path"]))["sha256"]==item["sha256"],"Model artifact changed")
    accepted={str((ROOT/x["path"]).resolve()):x for x in manifest["files"] if "sha256" in x}
    Engine,worker_verification=profile.import_verified_worker(worker_dir,dict(
        index_mlx=accepted[str((worker_dir/"index_mlx.py").resolve())],
        index_glossary=profile_meta["worker_import_verification"]["module_origins"]["index_glossary"]))
    versions={x:importlib.metadata.version(x) for x in ("mlx","mlx-metal")}
    require(versions=={"mlx":"0.32.5","mlx-metal":"0.32.5"},"Accepted runtime pair required")
    identity=dict(model_artifacts=[dict(relative_path=x["relative_path"],sha256=x["sha256"],bytes=x["bytes"])
                                   for x in profile_meta["model_artifacts"]],
                  model_config=json.loads((args.model/"config.json").read_text()),
                  runtime_inventory_sha256=runtime_verification["inventory_sha256"],
                  worker=worker_verification["module_origins"],versions=versions,
                  model_path=str(args.model.resolve()),mtp_depth=2,context_limit=2048,
                  cache_schema="kat-e08-coupled-v1")
    profile_pins={name:profile.artifact(args.profile_dir/name) for name in
                  ("summary.json","tokenized-inputs.json","results.jsonl","predeclared-plan.json")}
    profile_digest=profile.digest_json({name:value["sha256"] for name,value in profile_pins.items()})
    if args.mode=="series":
        require(smoke["identity_sha256"]==profile.digest_json(identity) and
                smoke["profile_digest"]==profile_digest,"Smoke model/runtime/profile identity differs")
        smoke_rows=[json.loads(line) for line in (args.smoke_receipt.parent/"results.jsonl").read_text().splitlines()]
        require(smoke_rows[-1]["type"]=="completed" and smoke_rows[-1]["summary"]["status"]=="PASS",
                "Smoke completed marker missing")
    plan=dict(mode=args.mode,cases=profile.CASES,fresh_state_cases=extra_cases(),profile_pins=profile_pins,
              variants=dict(A="actual accepted shipping Engine",B="cold segmented capture",C="actual warm full-state restore"),
              max_entries=MAX_ENTRIES,max_array_bytes=MAX_BYTES,helper=this_pin,
              profile_helper_sha256=PROFILE_SHA,profile_gate=profile_summary["conditional_gate_by_case"],
              drift_threshold=.05,all_serving_costs_in_latency=True,comparison_clock="outer A/C call wall including return-frame cleanup; original inner timing also retained",
              functional_fingerprints_excluded_from_timed_series=True)
    profile.write_json(out/"predeclared-plan.json",plan)
    metrics=Metrics(args.metrics)
    engine=runner=None
    records=[]
    with (out/"results.jsonl").open("x") as stream:
        def save(row):
            stream.write(json.dumps(row,ensure_ascii=False,allow_nan=False)+"\n");stream.flush();records.append(row)
        def run(operation,**tags):
            wait=metrics.cool();before=metrics.snapshot()
            call_started=time.perf_counter();result=operation();call_finished=time.perf_counter()
            after=metrics.snapshot()
            # Include return-frame cleanup, key/clone/restore and dispatch for BOTH actual A and prototype C.
            result=dict(result,inner_total_seconds=result["total_seconds"],
                        inner_run_seconds=result["run_seconds"],outer_call_wall_seconds=call_finished-call_started,
                        outer_overhead_seconds=(call_finished-call_started)-result["total_seconds"],
                        total_seconds=call_finished-call_started,
                        run_seconds=(call_finished-call_started)-result["count_seconds"])
            row=dict(result,**tags,metrics_before=before,metrics_after=after,thermal_wait_seconds=wait,
                     thermal_valid=before["thermal"]<2 and after["thermal"]<2,
                     cache_events=copy.deepcopy(runner.store.events),
                     cache_counters=dict(lookup_matches=runner.store.hits,lookup_misses=runner.store.misses,
                                         evictions=runner.store.evictions,entries=len(runner.store.entries),
                                         held_array_bytes=runner.store.bytes))
            save(row);print(json.dumps({k:row.get(k) for k in ("type","id","code","cache_hit","total_seconds")}),flush=True)
            return row
        try:
            save(dict(type="metadata",helper=this_pin,identity=identity,runtime_verification=runtime_verification,
                      worker_verification=worker_verification,started=time.time(),metrics_scope="request boundary snapshots, not sampled peaks"))
            engine=Engine(str(args.model));runner=Runner(engine,identity)
            engine_policy_digest=profile.digest_json({k:v for k,v in runner.identity.items() if k!="engine_epoch"})
            if args.mode=="series":
                require(smoke["engine_policy_sha256"]==engine_policy_digest,"Smoke actual Engine policy/ENV differs")
            save(dict(type="loaded",runtime=imported_runtime(),metrics=metrics.snapshot(),engine_policy_sha256=engine_policy_digest))
            specs=[prepare(engine,c) for c in profile.CASES]
            fresh=[prepare(engine,c) for c in extra_cases()]
            profile.write_json(out/"tokenized-inputs.json",dict(cases=specs+fresh,eos_token_ids=list(map(int,engine.tokenizer.eos_token_ids))))
            tokenized_input_sha=profile.sha256(out/"tokenized-inputs.json")
            if args.mode=="series":
                require(smoke["tokenized_input_sha256"]==tokenized_input_sha,"Smoke tokenizer/corpus identity differs")
            refs={}
            def same(row,reference,label):
                require(row["code"]==0 and row["output"]==reference["output"],label+" output differs")
                if "output_token_ids" in reference:
                    require((row["raw_output"],row["output_token_ids"],row["emitted_token_ids"])==
                            (reference["raw_output"],reference["output_token_ids"],reference["emitted_token_ids"]),
                            label+" raw/token IDs differ")
            if args.mode=="smoke":
                for spec in specs+fresh:
                    a=run(lambda s=spec:runner.worker(s),type="shipping_anchor",id=spec["id"])
                    f=run(lambda s=spec:runner.full(s),type="full_token_control",id=spec["id"])
                    same(f,a,"full/worker");refs[spec["id"]]=f
                    runner.store.clear("explicit cold fixture")
                    b=run(lambda s=spec:runner.run(s,"cold",True),type="cold",id=spec["id"])
                    same(b,f,"cold/full")
                    c=run(lambda s=spec:runner.run(s,"cache",True),type="warm",id=spec["id"])
                    same(c,f,"warm/full");require(c["cache_hit"] and c["mtp_active_observed"],"No genuine primed hit")
                # Same-prefix reuse after a different source, then original-source recovery.
                for switch_index,spec in enumerate((specs[0],fresh[0],specs[0],specs[2],fresh[1],specs[2],specs[3],fresh[2],specs[3])):
                    row=run(lambda s=spec:runner.run(s,"cache",True),type="source_language_glossary_switch",id=spec["id"])
                    same(row,refs[spec["id"]],"switch")
                    if switch_index in (1,2,4,5):
                        require(row["cache_hit"],"Different previous source did not use the same exact prefix")
                # Five exact keys prove the bounded LRU; the source-only same-prefix aliases do not count as extra entries.
                runner.store.clear("five-key LRU functional gate")
                lru_cases=[specs[0],specs[2],specs[3],fresh[2],fresh[3]]
                lru_keys=[exact_key(runner.identity,x)[0] for x in lru_cases]
                require(len(set(lru_keys))==5,"LRU fixtures do not have five distinct exact keys")
                evictions_before=runner.store.evictions
                for item in lru_cases[:4]:
                    row=run(lambda s=item:runner.run(s,"cache",True),type="lru_fill",id=item["id"])
                    same(row,refs[item["id"]],"LRU fill");require(not row["cache_hit"],"LRU fill unexpectedly hit")
                row=run(lambda:runner.run(lru_cases[0],"cache",True),type="lru_touch",id=lru_cases[0]["id"])
                same(row,refs[lru_cases[0]["id"]],"LRU touch");require(row["cache_hit"],"LRU touch missed")
                row=run(lambda:runner.run(lru_cases[4],"cache",True),type="lru_fifth_key",id=lru_cases[4]["id"])
                same(row,refs[lru_cases[4]["id"]],"LRU fifth key")
                require(runner.store.evictions==evictions_before+1 and lru_keys[1] not in runner.store.entries
                        and lru_keys[0] in runner.store.entries and len(runner.store.entries)==4
                        and runner.store.bytes<=MAX_BYTES,"Bounded LRU eviction was not exact")
                row=run(lambda:runner.run(lru_cases[1],"cache",True),type="lru_evicted_recovery",id=lru_cases[1]["id"])
                same(row,refs[lru_cases[1]["id"]],"Evicted-key recovery");require(not row["cache_hit"],"Evicted key hit stale state")
                spec=specs[0]
                for cold_phase in ("prefill","postdecode"):
                    runner.store.clear("cold pending cancellation")
                    commits_before=sum(x["kind"]=="commit" for x in runner.store.events)
                    row=run(lambda p=cold_phase:runner.run(spec,"cache",True,cancel_phase=p),
                            type="cold_pending_cancel",id=spec["id"],phase=cold_phase)
                    require(row["code"]==2 and not row["output"] and not runner.store.entries
                            and sum(x["kind"]=="commit" for x in runner.store.events)==commits_before,
                            "Cancelled cold request published a snapshot")
                    for recover in (fresh[0],spec):
                        row=run(lambda s=recover:runner.run(s,"cache",True),type="cold_cancel_recovery",id=recover["id"],phase=cold_phase)
                        same(row,refs[recover["id"]],"cold cancellation recovery")
                for phase in ("pre","prefill","decode","postdecode"):
                    row=run(lambda p=phase:runner.run(spec,"cache",True,cancel_phase=p),type="cancel",id=spec["id"],phase=phase)
                    require(row["code"]==2 and row["output"]=="" and row["emitted_token_ids"]==[],"Cancellation leaked output")
                    for recover in (fresh[0],spec):
                        row=run(lambda s=recover:runner.run(s,"cache",True),type="cancel_recovery",id=recover["id"],phase=phase)
                        same(row,refs[recover["id"]],"cancel recovery")
                limited=run(lambda:runner.run(spec,"cold",True,output_limit=4),type="output_limit",id=spec["id"])
                require(limited["code"]==1 and not limited["output"],"Output limit failed")
                large=prepare(engine,dict(profile.CASES[0],id="cache-input-limit",text=profile.CASES[0]["text"]*150),True)
                limited=run(lambda:runner.run(large,"cache",True),type="input_limit",id=large["id"])
                require(limited["code"]==1 and not limited["cache_lookup_performed"],"Input limit touched cache")
                row=run(lambda:runner.run(spec,"cache",True),type="limit_recovery",id=spec["id"]);same(row,refs[spec["id"]],"limit recovery")
                key,payload=exact_key(runner.identity,spec)
                runner.store.entries[key].sidecar=None
                row=run(lambda:runner.run(spec,"cache",True),type="stale_head_fallback",id=spec["id"])
                same(row,refs[spec["id"]],"stale sidecar fallback");require(not row["cache_hit"] and row["cache_miss_reason"],"Stale head became a hit")
                for fault in ("stale_backbone","mismatch_key","short_head_offset"):
                    entry=runner.store.entries[key]
                    if fault=="stale_backbone":
                        next(x for x in entry.backbone if type(x).__name__=="KVCache").offset+=1
                    elif fault=="mismatch_key":
                        entry.payload["target"]="invalid-key-test"
                    else:
                        next(x for x in runner.priming._flat_cache_entries(entry.sidecar.mtp_cache) if hasattr(x,"offset")).offset=0
                    row=run(lambda:runner.run(spec,"cache",True),type=fault+"_fallback",id=spec["id"])
                    same(row,refs[spec["id"]],fault);require(not row["cache_hit"] and row["cache_miss_reason"],"Invalid snapshot became hit")
                entry=None  # The negative-fixture local must not retain an evicted snapshot across unload.
                runner.release("explicit unload");engine.close();engine=None
                save(dict(type="unloaded",metrics=metrics.snapshot(),cache_entries=len(runner.store.entries),
                          cache_events=copy.deepcopy(runner.store.events)))
                engine=Engine(str(args.model));runner=Runner(engine,identity)
                row=run(lambda:runner.run(spec,"cache",True),type="reload_miss",id=spec["id"])
                same(row,refs[spec["id"]],"reload");require(not row["cache_hit"],"Unload retained snapshot")
                row=run(lambda:runner.run(spec,"cache",True),type="reload_hit",id=spec["id"]);same(row,refs[spec["id"]],"reload hit")
                require(row["cache_hit"],"Reload did not create an actual reusable state")
                result=dict(status="PASS",scope="research functional smoke only",helper_sha256=this_pin["sha256"],
                            identity_sha256=profile.digest_json(identity),profile_digest=profile_digest,
                            engine_policy_sha256=engine_policy_digest,tokenized_input_sha256=tokenized_input_sha,
                            requests=sum("code" in r for r in records),cache_events=runner.store.events,
                            references={k:{field:v[field] for field in ("output","raw_output","output_token_ids","emitted_token_ids")}
                                        for k,v in refs.items()},
                            product_or_device_acceptance=False,completed=time.time())
            else:
                by_id={s["id"]:s for s in specs}
                for block in profile.SCHEDULE:
                    variant="shipping" if block["variant"]=="full" else "cache"
                    before_clear=metrics.snapshot();held_before=runner.store.bytes
                    runner.store.clear("new "+block["block"]);runner.clear_owned();engine.mx.clear_cache()
                    save(dict(type="cache_clear",block=block["block"],held_array_bytes_before=held_before,
                              metrics_before=before_clear,metrics_after=metrics.snapshot(),held_array_bytes_after=runner.store.bytes))
                    # Same four conditioning inputs. C performs real cold capture, A stays uncached.
                    for spec in specs:
                        if variant=="cache":
                            cold_key,_=exact_key(runner.identity,spec)
                            runner.store.entries.pop(cold_key,None)
                        row=run(lambda s=spec,v=variant:runner.worker(s) if v=="shipping" else runner.run(s,"cache"),
                                type="conditioning",id=spec["id"],block=block["block"],variant=variant)
                        require(row["code"]==0 and (variant=="shipping" or not row["cache_hit"]),"Conditioning was not a real cold/control request")
                        same(row,smoke["references"][spec["id"]] if variant=="cache" else
                             {"output":smoke["references"][spec["id"]]["output"]},"conditioning")
                    order=[x["id"] for x in profile.ordered(block)]
                    for key in order:
                        spec=by_id[key]
                        row=run(lambda s=spec,v=variant:runner.worker(s) if v=="shipping" else runner.run(s,"cache"),
                                type="result",id=key,block=block["block"],pair=block["pair"],variant=variant)
                        require(row["code"]==0 and (variant=="shipping" or row["cache_hit"]),"Measured request was not a completed real hit/control")
                        same(row,smoke["references"][key] if variant=="cache" else
                             {"output":smoke["references"][key]["output"]},"measured")
                measured=[r for r in records if r["type"]=="result"]
                first={r["id"]:r for r in measured if r["block"]=="control-begin"}
                last={r["id"]:r for r in measured if r["block"]=="control-end"}
                drift=sum(r["total_seconds"] for r in last.values())/sum(r["total_seconds"] for r in first.values())-1
                pairs=[]
                for pair in (1,2,3):
                    a=[r for r in measured if r["pair"]==pair and r["variant"]=="shipping"]
                    c=[r for r in measured if r["pair"]==pair and r["variant"]=="cache"]
                    require(all(next(x for x in a if x["id"]==r["id"])["output"]==r["output"] for r in c),"Timed worker/hit text differs")
                    pairs.append(dict(pair=pair,delta=sum(x["total_seconds"] for x in c)/sum(x["total_seconds"] for x in a)-1))
                per_case=[]
                for key in by_id:
                    a=statistics.median(r["total_seconds"] for r in measured if r["id"]==key and r["variant"]=="shipping" and r["pair"]!=0)
                    c=statistics.median(r["total_seconds"] for r in measured if r["id"]==key and r["variant"]=="cache")
                    cold=statistics.median(r["total_seconds"] for r in records if r["type"]=="conditioning" and r["id"]==key and r["variant"]=="cache")
                    d=last[key]["total_seconds"]/first[key]["total_seconds"]-1
                    per_case.append(dict(id=key,cache_key=exact_key(runner.identity,by_id[key])[0],shipping_median_seconds=a,warm_hit_median_seconds=c,cold_miss_median_seconds=cold,
                                         control_drift=d,cold_penalty_seconds=cold-a,
                                         additional_hits_to_amortize_cold=math.ceil(max(0.,cold-a)/(a-c)) if a>c else None,
                                         exact_case_speed_claim_allowed=abs(drift)<=.05 and abs(d)<=.05 and all(r["thermal_valid"] for r in measured)))
                result=dict(status="COMPLETED_SCREEN",helper_sha256=this_pin["sha256"],pairs=pairs,control_drift=drift,per_case=per_case,
                            precise_speed_claim_allowed=abs(drift)<=.05 and all(r["thermal_valid"] for r in measured),
                            requests=len(measured),conditioning_requests=sum(r["type"]=="conditioning" for r in records),
                            p95_acceptance=False,product_or_device_acceptance=False)
            profile.write_json(out/"summary.json",result)
            runner.release("final close");engine.close();engine=None
            save(dict(type="completed",summary=result,metrics=metrics.snapshot(),finished=time.time()))
        except BaseException as error:
            save(dict(type="failed",error_type=type(error).__name__,error=str(error),finished=time.time()))
            raise
        finally:
            if engine is not None:
                if runner is not None and runner.owner_host is not None:runner.release("error cleanup")
                engine.close()


if __name__=="__main__":
    main()
