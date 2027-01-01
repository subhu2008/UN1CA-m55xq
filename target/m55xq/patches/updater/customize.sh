# shellcheck disable=SC2034
SKIPUNZIP=1

if [ -f "$WORK_DIR/system/system/priv-app/ChoiDujour/ChoiDujour.apk" ]; then
    LOG "! ChoiDujour is already bundled. Skipping UnicaOTA"
    return 0
fi

ADD_TO_WORK_DIR "$MODPATH" "system" "." 0 0 755 "u:object_r:system_file:s0"

CERT_PREFIX="aosp"
if $ROM_IS_OFFICIAL; then
    CERT_PREFIX="unica"
fi

if [ -f "$SRC_DIR/security/unicaota.x509.pem" ] && [ -f "$SRC_DIR/security/unicaota.pk8" ]; then
    SIGN_CERT="$SRC_DIR/security/unicaota.x509.pem"
    SIGN_KEY="$SRC_DIR/security/unicaota.pk8"
    SIGN_LABEL="unicaota"
else
    SIGN_CERT="$SRC_DIR/security/${CERT_PREFIX}_platform.x509.pem"
    SIGN_KEY="$SRC_DIR/security/${CERT_PREFIX}_platform.pk8"
    SIGN_LABEL="${CERT_PREFIX}_platform"
    LOG "! UNICAOTA_KEY_* not available; falling back to ${SIGN_LABEL}"
fi

LOG "- Signing /system/system/priv-app/UnicaOTA/UnicaOTA.apk with ${SIGN_LABEL}"
EVAL "signapk \"$SIGN_CERT\" \"$SIGN_KEY\" \"$WORK_DIR/system/system/priv-app/UnicaOTA/UnicaOTA.apk\" \"$WORK_DIR/system/system/priv-app/UnicaOTA/UnicaOTA.apk.signed\"" || return 1
EVAL "mv -f \"$WORK_DIR/system/system/priv-app/UnicaOTA/UnicaOTA.apk.signed\" \"$WORK_DIR/system/system/priv-app/UnicaOTA/UnicaOTA.apk\"" || return 1
EVAL "chmod 644 \"$WORK_DIR/system/system/priv-app/UnicaOTA/UnicaOTA.apk\"" || return 1

DECODE_APK "system" "system/priv-app/SecSettings/SecSettings.apk"

# Add Software update entry pointing to UnicaOTA (stock OTA is disabled by unica/mods/settings)
while IFS= read -r f; do
    f="${f//$MODPATH\/SecSettings.apk\//}"

    if [ ! -f "$APKTOOL_DIR/system/priv-app/SecSettings/SecSettings.apk/$f" ] || \
            [[ "$f" != *".xml" ]]; then
        LOG "- Adding \"$f\" to /system/system/priv-app/SecSettings.apk"
        EVAL "mkdir -p \"$(dirname "$APKTOOL_DIR/system/priv-app/SecSettings/SecSettings.apk/$f")\""
        EVAL "cp -a \"$MODPATH/SecSettings.apk/${f//\$/\\$}\" \"$APKTOOL_DIR/system/priv-app/SecSettings/SecSettings.apk/${f//\$/\\$}\""
    else
        LOG "- Patching \"$f\" in /system/system/priv-app/SecSettings.apk"
        if [[ "$f" == *"res/values"* ]]; then
            PATCH_INST="/<\/resources>/i"
            CONTENT="$(sed -e "/?xml/d" -e "/resources>/d" "$MODPATH/SecSettings.apk/$f")"
        else
            PATCH_INST="$(head -n 1 "$MODPATH/SecSettings.apk/$f")"
            CONTENT="$(tail -n +2 "$MODPATH/SecSettings.apk/$f")"
        fi
        CONTENT="$(sed -e "s/\"/\\\\\"/g" -e "s/\\$/\\\\$/g" -e "s/ /\\\ /g" -e "s/\\\\n/\\\\\\\\\n/g" <<< "$CONTENT")"
        CONTENT="$(sed -E ':a;N;$!ba;s/\r{0,1}\n/\\n/g' <<< "$CONTENT")"
        EVAL "sed -i \"$PATCH_INST $CONTENT\" \"$APKTOOL_DIR/system/priv-app/SecSettings/SecSettings.apk/$f\""
    fi
done < <(find "$MODPATH/SecSettings.apk" -type f)

unset CERT_PREFIX SIGN_CERT SIGN_KEY SIGN_LABEL PATCH_INST CONTENT
