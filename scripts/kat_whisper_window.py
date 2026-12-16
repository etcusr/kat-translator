"""Reuse the language detector's first window in compatible Whisper builds."""


def reuse_first_window(source: str) -> str:
    # Keep upstream's language detector and KV reset. Only the first window at
    # zero offset has already populated the cross-attention cache in this call.
    changes = [
        ("    // auto-detect language if not specified",
         "    bool kat_first_window = false;\n    // auto-detect language if not specified"),
        ("        params.language = whisper_lang_str(lang_id);",
         """        params.language = whisper_lang_str(lang_id);
        kat_first_window = params.offset_ms == 0 && params.audio_ctx == 0 &&
            state->exp_n_audio_ctx == 0 && !params.encoder_begin_callback && !params.progress_callback;"""),
        ("        if (!whisper_encode_internal(*ctx, *state, seek, params.n_threads, params.abort_callback, params.abort_callback_user_data)) {",
         """        const bool reuse = kat_first_window && seek == 0;
        kat_first_window = false;
        if (reuse && params.abort_callback && params.abort_callback(params.abort_callback_user_data)) {
            return -6;
        }
        if (!reuse && !whisper_encode_internal(*ctx, *state, seek, params.n_threads, params.abort_callback, params.abort_callback_user_data)) {""")
    ]
    for before, after in changes:
        if source.count(before) != 1:
            raise ValueError("Recheck Whisper window reuse for this revision")
        source = source.replace(before, after)
    return source
