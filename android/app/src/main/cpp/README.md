# libnspanel_voice

The microWakeWord feature extractor for the panel's wake word.

- `tensorflow/lite/experimental/microfrontend/lib/` - TensorFlow's micro_frontend,
  unchanged (Apache-2.0). Taken via brownard/Ava (Apache-2.0), which ships the same files.
- `kissfft/` - kissfft (BSD-3-Clause, Mark Borgerding), included by `kiss_fft_int16.cc`
  in 16-bit fixed point; not compiled on its own.
- `voice_frontend.{h,cc}` - the settings microWakeWord trains with (30 ms window, 10 ms
  step, 40 channels 125-7500 Hz, noise reduction, PCAN, log scale). Not tunable: the
  model only works on the features it was trained on.
- `voice_jni.cc` - the JNI for `voice/MicroFrontend.kt`.

`tool/voice_frontend/check.sh` compiles this on a desktop and asserts the output is
bit-identical to `pymicro-features` (what the microWakeWord trainer uses) for several
chunk sizes. Run it after touching anything here.
