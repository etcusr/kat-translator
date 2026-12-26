file(SHA256 "${VAD}" digest)
if(NOT digest STREQUAL "9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6")
 message(FATAL_ERROR "Exact Kat Silero VAD mismatch")
endif()
