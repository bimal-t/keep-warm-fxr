#!/bin/zsh
# Render the film on FXRender instead of this Mac, then finish it.
#
#   src/cloud_render.sh plan      upload + estimate, print the cost, submit nothing
#   src/cloud_render.sh submit    submit the jobs in fxr-batch.toml (safe to re-run)
#   src/cloud_render.sh status    where each shot stands
#   src/cloud_render.sh fetch     wait for the jobs, download frames to renders/final, check counts
#   src/cloud_render.sh finish    grade the frames, run QC, encode if audio/mix.wav exists
#   src/cloud_render.sh all       submit + fetch + finish
#
# Needs fxr 1.1+ (fxr login done once). Override the binary with FXR=/path/to/fxr.
# Set YES=1 to submit even when the estimate is more than your remaining render time.
set -euo pipefail
cd "$(dirname $0)/.."

FXR=${FXR:-$(command -v fxr || echo ~/fxrender/fxr-macos-aarch64/fxr)}
MANIFEST=fxr-batch.toml
FRAMES=renders/final
PY=.venv/bin/python
typeset -A LEN; LEN=(1 78 2 74 3 56 4 84 5 104 6 84)     # keep in step with src/render_final.py

[[ -x $FXR ]] || { echo "fxr not found: set FXR=/path/to/fxr"; exit 1 }
$FXR batch --help >/dev/null 2>&1 || { echo "this fxr has no 'batch' command: need fxr 1.1 or newer"; exit 1 }

submit_args=()
[[ ${YES:-0} == 1 ]] && submit_args+=(--yes)

case ${1:-} in
  plan)
    $FXR whoami
    $FXR batch submit $MANIFEST --dry-run
    ;;
  submit)
    $FXR whoami
    for s in 1 2 3 4 5 6; do
      grep -q "^name *= *\"$s\"" $MANIFEST || continue
      [[ -f build/shot$s.blend ]] || { echo "build/shot$s.blend is missing: run zsh src/rebuild.sh $s"; exit 1 }
    done
    $FXR batch submit $MANIFEST $submit_args
    ;;
  status)
    $FXR batch status $MANIFEST
    ;;
  fetch)
    mkdir -p $FRAMES
    $FXR batch wait $MANIFEST --download $FRAMES
    # every submitted shot must have all its frames before we grade
    bad=0
    for s in 1 2 3 4 5 6; do
      grep -q "^name *= *\"$s\"" $MANIFEST || continue
      n=$(ls $FRAMES/s${s}_*.exr 2>/dev/null | wc -l | tr -d ' ')
      if [[ $n -ne ${LEN[$s]} ]]; then echo "shot $s: $n of ${LEN[$s]} frames"; bad=1; fi
    done
    [[ $bad == 0 ]] || { echo "some shots are incomplete"; exit 1 }
    echo "all frames present in $FRAMES"
    ;;
  finish)
    $PY src/final.py $FRAMES renders/graded
    $PY src/qc.py
    if [[ -f audio/mix.wav ]]; then
      mkdir -p output
      ffmpeg -y -framerate 24 -i renders/graded/f_%04d.png -i audio/mix.wav \
        -vf "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p" \
        -c:v libx264 -preset veryslow -crf 13 -tune grain \
        -colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv \
        -c:a aac -b:a 320k -movflags +faststart output/Keep_Warm.mp4
      echo "wrote output/Keep_Warm.mp4"
    else
      echo "no audio/mix.wav yet: skipped the encode (see README step 4)"
    fi
    ;;
  all)
    $0 submit && $0 fetch && $0 finish
    ;;
  *)
    sed -n '2,12p' $0 | sed 's/^# \{0,1\}//'
    exit 1
    ;;
esac
