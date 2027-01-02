# Stop the vendor Codec2 HAL before tearing down its output surface. The
# default Android 16 ordering leaves stale buffers and surfaces behind while
# Instagram switches reels, causing the video renderer to drop/glitch frames.
SET_PROP "system" "debug.codec2.stop_hal_before_surface" "1"

# Re-enable SurfaceFlinger client composition caching and HWC composition
# strategy prediction without disabling live blur or switching away from skiagl.
# /vendor/build.prop ships these as 1 and 0 respectively; override vendor so
# late-loaded vendor props cannot force them back.
for prop in "debug.sf.disable_client_composition_cache=0" \
            "debug.sf.predict_hwc_composition_strategy=1"; do
    KEY="${prop%%=*}"
    VAL="${prop#*=}"
    if [ -n "$(GET_PROP "system" "$KEY")" ]; then
        SET_PROP "system" "$KEY" "$VAL"
    fi
    SET_PROP "vendor" "$KEY" "$VAL"
done
unset prop KEY VAL
