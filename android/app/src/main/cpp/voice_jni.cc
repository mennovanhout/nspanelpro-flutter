// JNI for MicroFrontend.kt: create, feed 16-bit PCM, destroy.
#include <jni.h>

#include <vector>

#include "voice_frontend.h"

namespace {
constexpr float kFeatureScale = 0.0390625f;  // as pymicro-features/ESPHome
}

extern "C" {

JNIEXPORT jlong JNICALL
Java_nl_mennovanhout_nspanel_1app_voice_MicroFrontend_nativeCreate(JNIEnv*, jclass) {
  return reinterpret_cast<jlong>(voice::FrontendCreate());
}

JNIEXPORT void JNICALL
Java_nl_mennovanhout_nspanel_1app_voice_MicroFrontend_nativeDestroy(JNIEnv*, jclass,
                                                                    jlong handle) {
  voice::FrontendDestroy(reinterpret_cast<voice::Frontend*>(handle));
}

// Returns the completed 10 ms slices for `count` samples, flattened
// (slices * 40 floats), already scaled to microWakeWord's float features.
JNIEXPORT jfloatArray JNICALL
Java_nl_mennovanhout_nspanel_1app_voice_MicroFrontend_nativeProcess(
    JNIEnv* env, jclass, jlong handle, jshortArray samples, jint count) {
  auto* f = reinterpret_cast<voice::Frontend*>(handle);
  const int maxSlices = count / voice::kStepSamples + 2;
  std::vector<uint16_t> out(static_cast<size_t>(maxSlices) * voice::kFeatureSize);
  jshort* pcm = env->GetShortArrayElements(samples, nullptr);
  const int slices = voice::FrontendProcess(
      f, reinterpret_cast<const int16_t*>(pcm), static_cast<size_t>(count), out.data(),
      maxSlices);
  env->ReleaseShortArrayElements(samples, pcm, JNI_ABORT);
  const int n = slices * voice::kFeatureSize;
  jfloatArray result = env->NewFloatArray(n);
  if (result == nullptr || n == 0) return result;
  std::vector<jfloat> scaled(n);
  for (int i = 0; i < n; i++) scaled[i] = out[i] * kFeatureScale;
  env->SetFloatArrayRegion(result, 0, n, scaled.data());
  return result;
}

}  // extern "C"
