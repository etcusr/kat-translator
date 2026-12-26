# Same scheduler cancellation and first-window reuse as accepted Android CPU engine.
file(SHA256 "${upstream}/src/whisper.cpp" source_digest)
if(NOT source_digest STREQUAL "11a5b65894485c357239d5cdc4bbb407782fadfc9bf23f85927bf8a082957d71")
  message(FATAL_ERROR "Whisper patch input drift")
endif()
file(READ "${upstream}/src/whisper.cpp" source)
string(REPLACE [==[bool   sched_reset = true) {]==] [==[bool   sched_reset = true,
      ggml_abort_callback   abort_callback = nullptr,
                    void * abort_callback_data = nullptr) {]==] source "${source}")
string(REPLACE [==[        auto * fn_set_n_threads =]==] [==[        auto * fn_set_abort = (ggml_backend_set_abort_callback_t)
            ggml_backend_reg_get_proc_address(reg, "ggml_backend_set_abort_callback");
        if (fn_set_abort) fn_set_abort(backend, abort_callback, abort_callback_data);

        auto * fn_set_n_threads =]==] source "${source}")
string(REPLACE [==[ggml_graph_compute_helper(sched, gf, n_threads)]==] [==[ggml_graph_compute_helper(sched, gf, n_threads, true, abort_callback, abort_callback_data)]==] source "${source}")
string(REPLACE [==[    // auto-detect language if not specified]==] [==[    bool kat_first_window = false;
    // auto-detect language if not specified]==] source "${source}")
string(REPLACE [==[        params.language = whisper_lang_str(lang_id);]==] [==[        params.language = whisper_lang_str(lang_id);
        kat_first_window = params.offset_ms == 0 && params.audio_ctx == 0 &&
            state->exp_n_audio_ctx == 0 && !params.encoder_begin_callback && !params.progress_callback;]==] source "${source}")
string(REPLACE [==[        if (!whisper_encode_internal(*ctx, *state, seek, params.n_threads, params.abort_callback, params.abort_callback_user_data)) {]==] [==[        const bool reuse = kat_first_window && seek == 0;
        kat_first_window = false;
        if (reuse && params.abort_callback && params.abort_callback(params.abort_callback_user_data)) {
            return -6;
        }
        if (!reuse && !whisper_encode_internal(*ctx, *state, seek, params.n_threads, params.abort_callback, params.abort_callback_user_data)) {]==] source "${source}")
string(SHA256 patched_digest "${source}")
if(NOT patched_digest STREQUAL "d339600647413c1e3a08c8f8331c4848df2ab5bce767ad4856257ee371a15fcb")
  message(FATAL_ERROR "Whisper patch output drift")
endif()
file(WRITE "${upstream}/src/whisper.cpp" "${source}")
