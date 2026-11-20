#include "voice_frontend.h"

#include <cstring>

#include "tensorflow/lite/experimental/microfrontend/lib/frontend.h"
#include "tensorflow/lite/experimental/microfrontend/lib/frontend_util.h"

namespace voice {

class Frontend {
 public:
  Frontend() {
    FrontendConfig c;
    std::memset(&c, 0, sizeof(c));
    c.window.size_ms = 30;
    c.window.step_size_ms = 10;
    c.filterbank.num_channels = kFeatureSize;
    c.filterbank.lower_band_limit = 125.0;
    c.filterbank.upper_band_limit = 7500.0;
    c.noise_reduction.smoothing_bits = 10;
    c.noise_reduction.even_smoothing = 0.025;
    c.noise_reduction.odd_smoothing = 0.06;
    c.noise_reduction.min_signal_remaining = 0.05;
    c.pcan_gain_control.enable_pcan = 1;
    c.pcan_gain_control.strength = 0.95;
    c.pcan_gain_control.offset = 80.0;
    c.pcan_gain_control.gain_bits = 21;
    c.log_scale.enable_log = 1;
    c.log_scale.scale_shift = 6;
    ok_ = FrontendPopulateState(&c, &state_, kSampleRate) != 0;
  }

  ~Frontend() {
    if (ok_) FrontendFreeStateContents(&state_);
  }

  bool ok() const { return ok_; }

  int Process(const int16_t* samples, size_t count, uint16_t* out,
              int max_slices) {
    int slices = 0;
    while (count > 0 && slices < max_slices) {
      size_t read = 0;
      FrontendOutput o = FrontendProcessSamples(&state_, samples, count, &read);
      if (read == 0) break;  // cannot happen with count > 0; never spin
      samples += read;
      count -= read;
      if (o.size == static_cast<size_t>(kFeatureSize)) {
        std::memcpy(out + slices * kFeatureSize, o.values,
                    kFeatureSize * sizeof(uint16_t));
        slices++;
      }
    }
    return slices;
  }

 private:
  FrontendState state_;
  bool ok_ = false;
};

Frontend* FrontendCreate() {
  auto* f = new Frontend();
  if (!f->ok()) {
    delete f;
    return nullptr;
  }
  return f;
}

void FrontendDestroy(Frontend* f) { delete f; }

int FrontendProcess(Frontend* f, const int16_t* samples, size_t count,
                    uint16_t* out, int max_slices) {
  return f ? f->Process(samples, count, out, max_slices) : 0;
}

}  // namespace voice
