#!/usr/bin/env bash
# Proves android/app/src/main/cpp's feature extractor is bit-identical to
# pymicro-features (what microWakeWord trains on). Needs gcc, g++, python3,
#   pip install pymicro-features numpy
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); C="$here/../../android/app/src/main/cpp"
L="$C/tensorflow/lite/experimental/microfrontend/lib"; w=$(mktemp -d); cd "$w"
for c in filterbank filterbank_util frontend frontend_util log_lut log_scale log_scale_util \
         noise_reduction noise_reduction_util pcan_gain_control pcan_gain_control_util window window_util; do
  gcc -c -O2 -I"$C" -I"$C/kissfft" "$L/$c.c" -o "$c.o"
done
g++ -O2 -I"$C" -I"$C/kissfft" "$L/fft.cc" "$L/fft_util.cc" "$L/kiss_fft_int16.cc" \
    "$C/voice_frontend.cc" "$here/main.cc" ./*.o -o fe -lm
python3 - <<'P'
import numpy as np, subprocess
from pymicro_features import MicroFrontend
rng=np.random.default_rng(1); sr=16000; t=np.arange(sr*3)/sr
sig=0.3*np.sin(2*np.pi*(200+300*t)*t)*(np.sin(2*np.pi*2*t)>0)+0.05*rng.standard_normal(t.size)
(np.clip(sig,-1,1)*32767).astype('<i2').tofile('a.raw')
b=open('a.raw','rb').read(); fe=MicroFrontend(); ref=[]; i=0
while i+320<=len(b):
    o=fe.process_samples(b[i:i+320]); i+=o.samples_read*2
    if o.features: ref.append(o.features)
ref=np.array(ref)
for chunk in (160,640,1000):
    ours=np.loadtxt(subprocess.check_output(['./fe','a.raw',str(chunk)]).decode().splitlines())
    d=np.abs(ours[:len(ref)]-ref).max()
    print(f'chunk {chunk}: {len(ours)} slices, max diff {d}'); assert d==0
print('bit-identical')
P
