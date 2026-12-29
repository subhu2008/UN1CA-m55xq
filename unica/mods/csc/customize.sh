# Enable Power off lock feature
SMALI_PATCH "system" "system/framework/framework.jar" \
    "smali_classes6/com/samsung/android/globalactions/util/SystemPropertiesWrapper.smali" "return" \
    'isBrazilianCountryISO()Z' 'true'
DECODE_APK "system_ext" "priv-app/SystemUI/SystemUI.apk"
SYSTEMUI_DEVICE_CONTROLLER="$(find "$APKTOOL_DIR/system_ext/priv-app/SystemUI/SystemUI.apk" \
    -type f -path '*/com/android/systemui/bixby2/controller/DeviceController.smali' -printf '%P\n' -quit)"
[ "$SYSTEMUI_DEVICE_CONTROLLER" ] || ABORT "DeviceController.smali not found in SystemUI.apk"
SMALI_PATCH "system_ext" "priv-app/SystemUI/SystemUI.apk" \
    "$SYSTEMUI_DEVICE_CONTROLLER" "return" \
    'isSupportPowerOffLock()Z' 'true'

# Hide Remote management tile in Settings app
DECODE_APK "system" "system/priv-app/SecSettings/SecSettings.apk"
REMOTE_SUPPORT_CONTROLLER="$(find "$APKTOOL_DIR/system/priv-app/SecSettings/SecSettings.apk" \
    -type f -path '*/com/samsung/android/settings/homepage/TopLevelRemoteSupportPreferenceController.smali' -printf '%P\n' -quit)"
[ "$REMOTE_SUPPORT_CONTROLLER" ] || ABORT "TopLevelRemoteSupportPreferenceController.smali not found in SecSettings.apk"
SMALI_PATCH "system" "system/priv-app/SecSettings/SecSettings.apk" \
    "$REMOTE_SUPPORT_CONTROLLER" "return" \
    'getAvailabilityStatus()I' '3'

unset SYSTEMUI_DEVICE_CONTROLLER REMOTE_SUPPORT_CONTROLLER
