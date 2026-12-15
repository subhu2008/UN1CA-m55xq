# Copyright (c) 2026 Salvo Giangreco
# SPDX-License-Identifier: GPL-3.0-or-later

# Galaxy M55 5G (GW9588 optical in-display fingerprint) fixes on S24 (e1q) base
# (HidlFingerprintSensorConfig sensorType=3 is handled by unica/patches/product_feature)

DECODE_APK "system" "system/framework/services.jar"

LOG "- Patching SemBiometricFeature & SemUdfpsOpticalHelper in services.jar"
python3 - "$APKTOOL_DIR/system/framework/services.jar" << 'EOF'
import os, re, sys

base = sys.argv[1]

# 1. SemBiometricFeature.smali
feat_path = os.path.join(base, "smali/com/android/server/biometrics/SemBiometricFeature.smali")
with open(feat_path, "r") as f:
    txt = f.read()

replacements = {
    "FEATURE_FINGERPRINT_JDM_HAL:Z": "v3",
    "FP_FEATURE_USE_AOSP_HAL:Z": "v3",
    "FP_FEATURE_EARLY_WAKE_UP:Z": "v3",
    "FP_FEATURE_SUPPORT_LOCAL_HBM_IN_HOUSE:Z": "v3",
    "FP_FEATURE_LOCAL_HBM:Z": "v2",
}
for field, reg in replacements.items():
    txt = re.sub(
        rf"sput-boolean v\d+, Lcom/android/server/biometrics/SemBiometricFeature;->{re.escape(field)}",
        f"sput-boolean {reg}, Lcom/android/server/biometrics/SemBiometricFeature;->{field}",
        txt,
    )

with open(feat_path, "w") as f:
    f.write(txt)

# 2. SemUdfpsOpticalHelper.smali (white sensor illumination color)
opt_path = os.path.join(base, "smali/com/android/server/biometrics/sensors/fingerprint/SemUdfpsOpticalHelper.smali")
with open(opt_path, "r") as f:
    opt = f.read()
opt = opt.replace('"00ff00"', '"ffffff"')
with open(opt_path, "w") as f:
    f.write(opt)
EOF
