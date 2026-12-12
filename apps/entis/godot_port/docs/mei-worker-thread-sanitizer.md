# MEI worker ThreadSanitizer check

The codec's Linux standalone build can instrument both the scalar codec and
the real CPU worker reservation, video seek and PCM segment pipeline. It
does not instrument the Godot mixer, renderer, or vendor Windows runtime
and should not be used to claim that those components are race-free.

```sh
cmake -S godot_port/tools/codec -B "$PRIVATE_BUILD" \
  -DAU_SOURCE_DIR="$PINNED_ARC_UNPACKER" \
  -DYZK_BUILD_GDEXTENSION=OFF -DYZK_CODEC_CORE_TESTS=ON \
  -DYZK_CODEC_THREAD_SANITIZER=ON
cmake --build "$PRIVATE_BUILD" --target codec_check_targets
TSAN_OPTIONS=halt_on_error=1:exitcode=66 ctest --test-dir "$PRIVATE_BUILD" \
  --output-on-failure --timeout 180
TSAN_OPTIONS=halt_on_error=1:exitcode=66 \
  "$PRIVATE_BUILD/codec_mei_worker_concurrency_test" "$GAME_DIR/opening.mei"
```

No proprietary file is needed for ordinary CTest. Its generated positive
movie exercises two native lanes concurrently, denial of reservations while
results are still in flight, intentional generation retirement, then ordinary
picture and sample seek commits. The optional original movie checks the same
paths against actual predictors and audio blocks, without modifying the file.
The test-only memory ceilings are stress-test policy, not RSS measurements.
