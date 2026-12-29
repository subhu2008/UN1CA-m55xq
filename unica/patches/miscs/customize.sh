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

# Log crashrecovery APEX SHA-256 for One UI 8.5+ RescueParty reference
if [ -f "$WORK_DIR/system/system/apex/com.google.android.crashrecovery_compressed.apex" ]; then
    LOGW "crashrecovery APEX SHA-256: $(sha256sum "$WORK_DIR/system/system/apex/com.google.android.crashrecovery_compressed.apex" | cut -d ' ' -f 1)"
fi

# Dynamically disable the vendor build-fingerprint mismatch warning across shifted lambda indices
LOG "- Dynamically disabling vendor mismatch warning in services.jar"
python3 - "$APKTOOL_DIR/system/framework/services.jar" << 'PYEOF'
import os, re, sys

root = sys.argv[1]
pat = re.compile(
    r'(    const-string v\d+, "Build fingerprint is not consistent), warning user("\n\n'
    r'    invoke-static \{v\d+, v\d+\}, Landroid/util/Slog;->e\(Ljava/lang/String;Ljava/lang/String;\)I\n)\n'
    r'(?:    iget-object v\d+, p\d+, Lcom/android/server/wm/ActivityTaskManagerService\$LocalService;->this\$0:Lcom/android/server/wm/ActivityTaskManagerService;\n\n'
    r'    iget-object v\d+, v\d+, Lcom/android/server/wm/ActivityTaskManagerService;->mUiHandler:Lcom/android/server/wm/ActivityTaskManagerService\$UiHandler;\n\n'
    r'(?:.*\n){1,16}?'
    r'    invoke-virtual \{v\d+, v\d+\}, Landroid/os/Handler;->post\(Ljava/lang/Runnable;\)Z\n)'
)

hits = []
for base, _, files in os.walk(root):
    if "/smali" not in base:
        continue
    for fn in files:
        if fn.endswith(".smali") and "ActivityManagerService" in fn:
            fp = os.path.join(base, fn)
            txt = open(fp, "r", encoding="utf-8", errors="ignore").read()
            if "Build fingerprint is not consistent, warning user" in txt:
                hits.append((fp, txt))

if len(hits) != 1:
    print(f"WARNING: expected 1 vendor-mismatch hit, found {len(hits)}: {[h[0] for h in hits]}", file=sys.stderr)
    sys.exit(0)

fp, txt = hits[0]
new_txt, n = pat.subn(r"\1\2", txt)
if n != 1:
    print(f"WARNING: vendor-mismatch regex matched {n} times in {fp}; skipping", file=sys.stderr)
    sys.exit(0)

open(fp, "w", encoding="utf-8").write(new_txt)
print(f"Patched vendor mismatch warning in {os.path.relpath(fp, root)}")
PYEOF
