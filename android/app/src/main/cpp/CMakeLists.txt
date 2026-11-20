# libnspanel_voice: the microWakeWord feature extractor.
#
# TensorFlow's micro_frontend (Apache-2.0) with its bundled kissfft (BSD-3),
# copied unchanged from tensorflow/lite/experimental/microfrontend/lib and
# kissfft. kiss_fft_int16.cc compiles kissfft itself, inside a namespace, in
# 16-bit fixed point, so kiss_fft.c and kiss_fftr.c are not listed here.
# voice_frontend.cc is verified bit-identical to pymicro-features, which is
# what microWakeWord trains on (see android/app/src/main/cpp/README.md).
cmake_minimum_required(VERSION 3.22.1)
project(nspanel_voice C CXX)

set(MF tensorflow/lite/experimental/microfrontend/lib)

add_library(nspanel_voice SHARED
    ${MF}/fft.cc
    ${MF}/fft_util.cc
    ${MF}/kiss_fft_int16.cc
    ${MF}/filterbank.c
    ${MF}/filterbank_util.c
    ${MF}/frontend.c
    ${MF}/frontend_util.c
    ${MF}/log_lut.c
    ${MF}/log_scale.c
    ${MF}/log_scale_util.c
    ${MF}/noise_reduction.c
    ${MF}/noise_reduction_util.c
    ${MF}/pcan_gain_control.c
    ${MF}/pcan_gain_control_util.c
    ${MF}/window.c
    ${MF}/window_util.c
    voice_frontend.cc
    voice_jni.cc
)

target_include_directories(nspanel_voice PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}
    ${CMAKE_CURRENT_SOURCE_DIR}/kissfft
)
target_compile_options(nspanel_voice PRIVATE -O2)
# 16 KB page alignment, as newer Android NDKs want for shared libraries.
target_link_options(nspanel_voice PRIVATE "-Wl,-z,max-page-size=16384")
