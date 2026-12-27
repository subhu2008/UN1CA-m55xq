SET_PROP_IF_DIFF "vendor" "ro.oem_unlock_supported" "0"

# Better device/model detection in CoreRune
SMALI_PATCH "system" "system/framework/framework.jar" \
    "smali_classes6/com/samsung/android/rune/CoreRune.smali" "replace" \
    '<clinit>()V' \
    'ro.product.model' \
    'ro.product.vendor.model'
SMALI_PATCH "system" "system/framework/framework.jar" \
    "smali_classes6/com/samsung/android/rune/CoreRune.smali" "replace" \
    '<clinit>()V' \
    'ro.product.device' \
    'ro.product.vendor.device'

# shellcheck disable=SC2016
# Disable RescueParty (check across smali_classes* and log moves in One UI 8.5)
DECODE_APK "system" "system/framework/services.jar"
RESCUE_SMALI="$(find "$APKTOOL_DIR/system/framework/services.jar" -path '*/com/android/server/RescueParty.smali' -print -quit 2> /dev/null || true)"
if [ -n "$RESCUE_SMALI" ]; then
    # shellcheck disable=SC2016
    SMALI_PATCH "system" "system/framework/services.jar" \
        "${RESCUE_SMALI#"$APKTOOL_DIR/system/framework/services.jar/"}" "return" \
        '-$$Nest$smisDisabled()Z' \
        'true'
else
    RESCUE_SMALI="$(find "$APKTOOL_DIR/system/framework/services.jar" -name '*RescueParty*.smali' -print | head -n 10 || true)"
    LOGW "RescueParty.smali not found at com/android/server/RescueParty.smali; matches:"
    if [ -n "$RESCUE_SMALI" ]; then
        while IFS= read -r m; do
            LOGW "  ${m#"$APKTOOL_DIR/system/framework/services.jar/"}"
        done <<< "$RESCUE_SMALI"
    else
        LOGW "  (none)"
    fi
fi
unset RESCUE_SMALI

# Better model detection in FreecessController
SMALI_PATCH "system" "system/framework/services.jar" \
    "smali/com/android/server/am/FreecessController.smali" "replace" \
    '<clinit>()V' \
    'ro.product.model' \
    'ro.product.vendor.model'
