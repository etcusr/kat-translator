#!/usr/bin/env python3
"""Fail-closed encoder-only buffer selection for separate debug-only Q8 library."""
import pathlib, sys
s = pathlib.Path(sys.argv[1]).read_text()
def replace(a,b,expected=1):
    global s
    if s.count(a) != expected:
        raise RuntimeError("Whisper source pin changed: " + a[:80])
    s=s.replace(a,b,1)
replace("    buft_list_t buft_list = make_buft_list(wctx.params);\n\n    auto create_tensor", '''    buft_list_t buft_list = make_buft_list(wctx.params);
    // This library is only selected after exact file digest verification by OfflineMedia.
    // Fail explicitly for any unexpected model/buffer configuration, rather than silently fall back.
    if (hparams.n_audio_ctx != 1500 || hparams.n_audio_state != 1280 ||
        hparams.n_audio_layer != 32 || hparams.n_text_layer != 4 ||
        hparams.n_mels != 128 || hparams.ftype != 7) {
        WHISPER_LOG_ERROR("%s: encoder experiment requires exact turbo Q8 model dimensions\\n", __func__);
        return false;
    }
    auto normal = buft_list;
    normal.erase(std::remove_if(normal.begin(), normal.end(), [](const auto & p) {
        return std::strcmp(ggml_backend_buft_name(p.second), "CPU_KLEIDIAI") == 0;
    }), normal.end());
    int selected_encoder = 0, selected_other = 0;
    auto create_tensor''')
replace("        ggml_backend_buffer_type_t buft = select_weight_buft(hparams, meta, op, buft_list);", '''        const bool eligible = system == ASR_SYSTEM_ENCODER &&
            meta->type == GGML_TYPE_Q8_0 && op == GGML_OP_MUL_MAT;
        ggml_backend_buffer_type_t buft = select_weight_buft(hparams, meta, op, eligible ? buft_list : normal);
        if (buft && std::strcmp(ggml_backend_buft_name(buft), "CPU_KLEIDIAI") == 0) {
            if (eligible) ++selected_encoder;
            else ++selected_other;
        }''', expected=2)
replace("    // allocate tensors in the backend buffers\n    for (auto & p : ctx_map) {", '''    if (selected_encoder != 192 || selected_other != 0) {
        WHISPER_LOG_ERROR("%s: requested encoder-only KleidiAI path was not available\\n", __func__);
        return false;
    }
    // allocate tensors in the backend buffers
    for (auto & p : ctx_map) {''', expected=2)
pathlib.Path(sys.argv[2]).write_text(s)
