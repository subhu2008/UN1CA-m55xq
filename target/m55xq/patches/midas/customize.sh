# Stock m55xq does not ship /vendor/etc/midas/, and because
# TARGET_PLATFORM_SDK_VERSION=36, unica/patches/legacy/customize.sh skips both
# the a73xqxx MIDAS models (-lt 35) and source midas_config.json (-lt 36).
# Without midas_config.json, PhotoRemasterService fails MidasAIConfigs::ParseConfig
# and aborts inside AIupscale_1x::DeInit() with a Scudo misaligned pointer error.
#
# unica/patches/saiv/customize.sh runs after target patches and adds
# moire_detection.tflite, SRIBMQA_aiFiQA_V100_FP32.tflite,
# SRIBMQA_aiIQA_V100_FP32.tflite, and ensures ro.product.device is listed in
# midasSR_devices.
if [ ! -f "$WORK_DIR/vendor/etc/midas/midas_config.json" ]; then
    LOG "- Installing MIDAS models and midas_config.json"
    if [ -d "$WORK_DIR/vendor/etc/midas" ]; then
        DELETE_FROM_WORK_DIR "vendor" "etc/midas"
    fi
    ADD_TO_WORK_DIR "a73xqxx" "vendor" \
        "etc/midas" 0 2000 755 "u:object_r:vendor_configs_file:s0"
    ADD_TO_WORK_DIR "$SOURCE_FIRMWARE" "vendor" \
        "etc/midas/midas_config.json" 0 0 644 "u:object_r:vendor_configs_file:s0"
fi
