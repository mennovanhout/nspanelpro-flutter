// The microWakeWord feature extractor: TensorFlow's micro_frontend with the
// exact settings microWakeWord trains with (pymicro-features, ESPHome). A
// model is only as good as its features, so these numbers are not tunable.
#pragma once

#include <cstddef>
#include <cstdint>

namespace voice {

constexpr int kSampleRate = 16000;
constexpr int kFeatureSize = 40;   // mel channels per 10 ms slice
constexpr int kStepSamples = 160;  // 10 ms at 16 kHz

class Frontend;

// Opaque handle for JNI and the desktop test.
Frontend* FrontendCreate();
void FrontendDestroy(Frontend* f);

// Feeds `count` 16-bit mono samples. Writes one 40-value slice per completed
// 10 ms step to `out` (capacity `max_slices` slices) and returns how many it
// wrote. Values are the frontend's uint16 output; scale by 0.0390625 for the
// float features microWakeWord's quantisation expects.
int FrontendProcess(Frontend* f, const int16_t* samples, size_t count,
                    uint16_t* out, int max_slices);

}  // namespace voice
