"""Read accepted independent frontend buffers; leave all LLM values untouched."""
import contextlib
import threading
import torch

TOKENS = (('audio_start', 248070), ('audio_end', 248071), ('audio_pad', 248076))

def from_saved_frontend(embedding, tensors, initialization):
    assert embedding.weight.dtype == torch.bfloat16 and embedding.weight.ndim == 2
    assert not embedding.weight.requires_grad and embedding.weight.grad is None
    hidden = int(embedding.weight.shape[1])
    device = embedding.weight.device
    assert set(tensors) == {name for name, _ in TOKENS}
    original_weight_identity = (id(embedding.weight), embedding.weight.data_ptr(),
        tuple(embedding.weight.shape), str(embedding.weight.dtype), embedding.weight._version)

    class Independent3(torch.nn.Module):
        def __init__(self):
            super().__init__()
            object.__setattr__(self, '_embedding', embedding)
            self._active_thread = None
            self._removed = False
            self._initialization = dict(initialization)
            self._original_weight_identity = original_weight_identity
            for name, _ in TOKENS:
                value = tensors[name]
                assert value.dtype == torch.bfloat16 and tuple(value.shape) == (hidden,)
                # Only these independently saved frontend buffers are copied.
                value = value.detach().clone().to(device=device)
                if name == 'audio_pad':
                    self.register_buffer(name, value, persistent=True)
                else:
                    self.register_parameter(name, torch.nn.Parameter(value, requires_grad=False))
            assert len({v.untyped_storage().data_ptr() for v in self.state_tensors().values()}) == 3
            assert all(v.untyped_storage().data_ptr() != embedding.weight.untyped_storage().data_ptr()
                       for v in self.state_tensors().values())
            self._handle = embedding.register_forward_hook(self._input_activation_hook)

        def _assert_language_metadata_untouched(self):
            w = self._embedding.weight
            assert (id(w), w.data_ptr(), tuple(w.shape), str(w.dtype), w._version) == self._original_weight_identity
            assert not w.requires_grad and w.grad is None
            assert all(tuple(getattr(self, name).shape) == (hidden,) and getattr(self, name).dtype == torch.bfloat16 for name, _ in TOKENS)

        def _input_activation_hook(self, module, args, output):
            self._assert_language_metadata_untouched()
            if self._active_thread is None:
                return output
            assert not self._removed and threading.get_ident() == self._active_thread
            assert module is self._embedding and len(args) == 1
            ids = args[0]
            assert ids.dtype in (torch.int32, torch.int64) and tuple(output.shape[:-1]) == tuple(ids.shape)
            assert output.dtype == torch.bfloat16 and output.device == device
            # Copy only ephemeral input activations. The language table and head
            # are untouched; autograd can reach the two new frontend parameters.
            result = output.clone()
            for name, token in TOKENS:
                mask = ids == token
                if bool(mask.any()):
                    result[mask] = getattr(self, name)
            self._assert_language_metadata_untouched()
            return result

        @contextlib.contextmanager
        def audio_context(self):
            assert not self._removed and self._active_thread is None
            self._assert_language_metadata_untouched()
            self._active_thread = threading.get_ident()
            try:
                yield
            finally:
                self._active_thread = None
                self._assert_language_metadata_untouched()

        def audit(self):
            self._assert_language_metadata_untouched()
            return dict(
                adapter='NEW_FIXED_SEED_INDEPENDENT3_AUDIO_INPUTCONNECTOR',
                independent_allocations=3, active_input_parameter_slots=2, current_trainable_input_parameters=sum(int(p.requires_grad) for p in self.parameters()),
                reserved_nonoptimized_audio_pad_buffers=1,
                token_ids=dict(TOKENS), initialization=dict(self._initialization),
                LLM_embedding_writes=0, LLM_source_rows_read_or_copied=0,
                special_token_input_activation_overrides=3,
                old_native633_equivalence_or_historical_quality_claim=False)

        def state_tensors(self):
            self._assert_language_metadata_untouched()
            values = {name: getattr(self, name) for name, _ in TOKENS}
            assert set(values) == {'audio_start', 'audio_end', 'audio_pad'}
            assert set(dict(self.named_parameters())) == {'audio_start', 'audio_end'}
            assert set(dict(self.named_buffers())) == {'audio_pad'}
            return values

        def freeze_for_inference(self):
            assert self._active_thread is None
            for p in self.parameters():
                p.requires_grad_(False)
                p.grad = None
            self._assert_language_metadata_untouched()

        def remove(self):
            assert self._active_thread is None and not self._removed
            self._assert_language_metadata_untouched()
            self._handle.remove()
            self._removed = True

    adapter = Independent3()
    adapter.freeze_for_inference()
    adapter.assert_frozen = adapter._assert_language_metadata_untouched
    return adapter
