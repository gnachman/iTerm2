cmake_minimum_required(VERSION 3.22)
project(buddywhisper C CXX)

set(CMAKE_CXX_STANDARD 17)

# whisper.cpp from a pinned release, checked against its hash, rather than vendored.
include(FetchContent)
FetchContent_Declare(
    whisper
    URL https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v1.9.6.tar.gz
    URL_HASH SHA256=7ab15dc88022d2425ad94dcffd8abbf1b6d7018089b4e48d6b40780738e0b445
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE
)
# Shared, so ggml can load its CPU backends at runtime (below).
set(BUILD_SHARED_LIBS ON CACHE BOOL "" FORCE)
set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)
# ggml's own thread pool, so no OpenMP runtime has to ship with the app.
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
# Tuned for the build machine's CPU otherwise, which isn't the phone's.
set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
# One CPU backend per instruction-set level, from plain ARMv8.0 up, and ggml picks the best the
# phone supports when it starts. A single build for newer CPUs would crash older ones (SIGILL);
# one for the oldest would leave dot products and half floats unused on most phones.
set(GGML_BACKEND_DL ON CACHE BOOL "" FORCE)
set(GGML_CPU_ALL_VARIANTS ON CACHE BOOL "" FORCE)
FetchContent_MakeAvailable(whisper)

add_library(buddywhisper SHARED whisper_jni.cpp)
target_link_libraries(buddywhisper PRIVATE whisper log)
target_compile_options(buddywhisper PRIVATE -Wall -Werror)
