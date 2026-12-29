#!/usr/bin/env bash
# Copyright (c) 2025 Salvo Giangreco
# SPDX-License-Identifier: GPL-3.0-or-later

# [
source "$SRC_DIR/scripts/utils/build_utils.sh" || exit 1

FRAMEWORK_DIR="$TOOLS_DIR/apktool/framework"
FRAMEWORK_TAG="$(GET_PROP "system" "ro.build.version.incremental")"

FORCE=false
JOBS="1"
PARTITION=""
FILE=""

HEAP_SIZE=""
THREAD_COUNT=""
INPUT_FILE=""
OUTPUT_PATH=""

BUILD()
{
    if [ ! -d "$OUTPUT_PATH" ]; then
        LOGE "Folder not found: ${OUTPUT_PATH//$SRC_DIR\//}"
        exit 1
    fi

    LOG "- Building ${INPUT_FILE//$WORK_DIR/}"

    # Samsung One UI 8.5 framework.jar leaves classes.dex near the 65535 DEX
    # method_ids ceiling; UN1CA's hooks can push smali/ just over (e.g. 65537).
    # Automatically spill high-level android/* subpackages into a new
    # smali_classes<N>/ dex (same BootClassLoader) when smali/ exceeds 64500.
    if [[ "$FILE" == "system/framework/framework.jar" ]] && [ -d "$OUTPUT_PATH/smali" ]; then
        python3 - "$OUTPUT_PATH" << 'PYEOF'
import os, re, shutil, sys

root = sys.argv[1]
smali_dir = os.path.join(root, "smali")
TARGET_LIMIT = 64500
PREFERRED_SUBPKGS = [
    "android/printservice",
    "android/print",
    "android/gesture",
    "android/companion",
    "android/adservices",
    "android/speech",
    "android/transition",
    "android/webkit",
    "android/telecom",
    "android/accounts",
    "android/accessibilityservice",
]

CLS_RE = re.compile(r'^\.class\s+.*?\s+(L[^;]+;)', re.M)
DEF_RE = re.compile(r'^\.method\s+.*?\s+([^\s(]+\([^)]*\)\S+)', re.M)
INV_RE = re.compile(r'invoke-[a-z/]+\s+\{[^}]*\},\s+(L[^;]+;->[^\s(]+\([^)]*\)\S+)')

def file_method_ids(path):
    txt = open(path, "r", encoding="utf-8", errors="ignore").read()
    ids = set()
    cm = CLS_RE.search(txt)
    if cm:
        cls = cm.group(1)
        for m in DEF_RE.finditer(txt):
            ids.add(f"{cls}->{m.group(1)}")
    for m in INV_RE.finditer(txt):
        ids.add(m.group(1))
    return ids

def scan_dir(base):
    per_file = {}
    all_ids = set()
    for cur, _, files in os.walk(base):
        for fn in files:
            if fn.endswith(".smali"):
                fp = os.path.join(cur, fn)
                ids = file_method_ids(fp)
                per_file[fp] = ids
                all_ids.update(ids)
    return per_file, all_ids

per_file, all_ids = scan_dir(smali_dir)
before = len(all_ids)
print(f"framework.jar smali/ method_ids: {before}")
if before <= TARGET_LIMIT:
    sys.exit(0)

# Pick next free smali_classes<N> index.
max_idx = 1
for entry in os.listdir(root):
    m = re.match(r'^smali_classes(\d+)$', entry)
    if m and os.path.isdir(os.path.join(root, entry)):
        max_idx = max(max_idx, int(m.group(1)))
dest_dex = os.path.join(root, f"smali_classes{max_idx + 1}")
os.makedirs(dest_dex, exist_ok=True)
dest_ids = set()

moved_pkgs = []
for sub in PREFERRED_SUBPKGS:
    if len(all_ids) <= TARGET_LIMIT:
        break
    src_sub = os.path.join(smali_dir, sub)
    if not os.path.isdir(src_sub):
        continue
    sub_files = [fp for fp in per_file if fp.startswith(src_sub + os.sep)]
    if not sub_files:
        continue
    sub_ids = set()
    for fp in sub_files:
        sub_ids.update(per_file[fp])
    if len(dest_ids | sub_ids) > 60000:
        continue
    dst_sub = os.path.join(dest_dex, sub)
    os.makedirs(os.path.dirname(dst_sub), exist_ok=True)
    shutil.move(src_sub, dst_sub)
    moved_pkgs.append(f"{sub} ({len(sub_files)} files)")
    for fp in sub_files:
        del per_file[fp]
    dest_ids.update(sub_ids)
    # Recompute remaining smali/ method_ids cleanly.
    all_ids = set()
    for ids in per_file.values():
        all_ids.update(ids)
    print(f"Moved {sub} -> {os.path.basename(dest_dex)}/; smali/ now has {len(all_ids)} method_ids")

if len(all_ids) > 65500:
    raise RuntimeError(
        f"framework.jar smali/ still has {len(all_ids)} method_ids after moving {moved_pkgs}"
    )
print(f"Rebalanced framework.jar: smali/ {before} -> {len(all_ids)} method_ids ({os.path.basename(dest_dex)}/ has {len(dest_ids)})")
PYEOF
    fi

    # Copy original META-INF
    mkdir -p "$OUTPUT_PATH/build/apk"
    cp -a "$OUTPUT_PATH/original/META-INF" "$OUTPUT_PATH/build/apk/META-INF"

    # Build APK with --shorten-resource-paths (https://developer.android.com/tools/aapt2#optimize_options)
    EVAL "apktool -JXmx${HEAP_SIZE}m b -j \"$THREAD_COUNT\" -p \"$FRAMEWORK_DIR\" -srp \"$OUTPUT_PATH\"" || exit 1

    local FILE_NAME
    FILE_NAME="$(basename "$INPUT_FILE")"

    if [[ "$INPUT_FILE" == *".apk" ]]; then
        local CERT_PREFIX="aosp"
        $ROM_IS_OFFICIAL && CERT_PREFIX="unica"

        LOG "- Signing ${INPUT_FILE//$WORK_DIR/}"
        EVAL "signapk \"$SRC_DIR/security/${CERT_PREFIX}_platform.x509.pem\" \"$SRC_DIR/security/${CERT_PREFIX}_platform.pk8\" \"$OUTPUT_PATH/dist/$FILE_NAME\" \"$OUTPUT_PATH/dist/temp.apk\"" || exit 1
        mv -f "$OUTPUT_PATH/dist/temp.apk" "$OUTPUT_PATH/dist/$FILE_NAME"
    else
        LOG "- Zipaligning ${INPUT_FILE//$WORK_DIR/}"
        EVAL "zipalign -p 4 \"$OUTPUT_PATH/dist/$FILE_NAME\" \"$OUTPUT_PATH/dist/temp\"" || exit 1
        mv -f "$OUTPUT_PATH/dist/temp" "$OUTPUT_PATH/dist/$FILE_NAME"
    fi

    mkdir -p "$(dirname "$INPUT_FILE")"
    mv -f "$OUTPUT_PATH/dist/$FILE_NAME" "$INPUT_FILE"
    rm -rf "$OUTPUT_PATH/build" && rm -rf "$OUTPUT_PATH/dist"

    if [ -d "${INPUT_FILE%/*}/oat" ]; then
        DELETE_FROM_WORK_DIR "$PARTITION" "${FILE%/*}/oat"
    fi
    if [ -f "${INPUT_FILE%/*}/$FILE_NAME.prof" ]; then
        DELETE_FROM_WORK_DIR "$PARTITION" "${FILE%/*}/$FILE_NAME.prof"
    fi
    if [ -f "${INPUT_FILE%/*}/$FILE_NAME.bprof" ]; then
        DELETE_FROM_WORK_DIR "$PARTITION" "${FILE%/*}/$FILE_NAME.bprof"
    fi
}

DECODE()
{
    if [ ! -f "$INPUT_FILE" ]; then
        LOGE "File not found: ${INPUT_FILE//$WORK_DIR/}"
        exit 1
    elif [ -d "$OUTPUT_PATH" ]; then
        if $FORCE; then
            rm -rf "$OUTPUT_PATH"
        else
            LOGE "Output directory already exists (${OUTPUT_PATH//$SRC_DIR\//}). Use --force flag if you want to overwrite it."
            exit 1
        fi
    fi

    if [[ "$(READ_BYTES_AT "$INPUT_FILE" "0" "4")" != "04034b50" ]]; then
        LOGE "File not valid: ${INPUT_FILE//$WORK_DIR/}"
        exit 1
    fi

    LOG "- Decoding ${INPUT_FILE//$WORK_DIR/}"

    # Decode APK with --no-debug-info, which will disassemble DEX file with the following flags:
    # - Disabled synthetic accessors comments
    # - Disabled debug info
    # - Use .locals directive instead of the .registers one
    # - Use a sequential numbering scheme for labels
    EVAL "apktool -JXmx${HEAP_SIZE}m d --no-debug-info -j \"$THREAD_COUNT\" -o \"$OUTPUT_PATH\" -p \"$FRAMEWORK_DIR\" -t \"$FRAMEWORK_TAG\" \"$INPUT_FILE\"" || exit 1
}

PREPARE_SCRIPT()
{
    local MEM_TOTAL_MB
    local MAX_THREADS

    if [[ "$#" == 0 ]]; then
        PRINT_USAGE
        exit 1
    fi

    ACTION="$1"
    if [[ "$ACTION" != "decode" ]] && [[ "$ACTION" != "d" ]] && \
            [[ "$ACTION" != "build" ]] && [[ "$ACTION" != "b" ]]; then
        PRINT_USAGE
        exit 1
    fi

    shift

    while [[ "$1" == "-"* ]]; do
        if [[ "$1" == "--force" ]] || [[ "$1" == "-f" ]]; then
            FORCE=true
        elif [[ "$1" == "--jobs" ]] || [[ "$1" == "-j" ]]; then
            shift; JOBS="$1"
            if ! [[ "$JOBS" =~ ^[1-9][0-9]*$ ]]; then
                LOGE "Jobs number not valid: $JOBS"
                exit 1
            fi
        else
            LOGE "Unknown option: $1"
            exit 1
        fi

        shift
    done

    MEM_TOTAL_MB="$(awk '/MemTotal/ { print int($2 / 1024) }' /proc/meminfo)"

    if [ "$JOBS" -gt "1" ]; then
        # Split 3/4 of total system memory between the requested instances
        HEAP_SIZE="$(bc -l <<< "scale=0; (($MEM_TOTAL_MB * 3) / 4) / $JOBS")"
        [ "$HEAP_SIZE" -lt "1024" ] && HEAP_SIZE="1024"

        MAX_THREADS="$(bc -l <<< "scale=0; $(nproc) / $JOBS")"
        [ "$MAX_THREADS" -lt "1" ] && MAX_THREADS="1"
        [ -n "$GITHUB_ACTIONS" ] && MAX_THREADS="1"

        # Do not use more threads than half the heap in GB
        THREAD_COUNT="$(bc -l <<< "scale=0; $HEAP_SIZE / (1024 * 2)")"
        [ "$THREAD_COUNT" -gt "$MAX_THREADS" ] && THREAD_COUNT="$MAX_THREADS"
        [ "$THREAD_COUNT" -lt "1" ] && THREAD_COUNT="1"
    else
        # https://github.com/iBotPeaches/Apktool/blob/main/scripts/linux/apktool#L61
        HEAP_SIZE="1024"

        MAX_THREADS="$(nproc)"
        [ -n "$GITHUB_ACTIONS" ] && MAX_THREADS="1"

        # Do not use more threads than half the total system memory in GB
        THREAD_COUNT="$(bc -l <<< "scale=0; $MEM_TOTAL_MB / (1024 * 2)")"
        [ "$THREAD_COUNT" -gt "$MAX_THREADS" ] && THREAD_COUNT="$MAX_THREADS"
        [ "$THREAD_COUNT" -lt "1" ] && THREAD_COUNT="1"
    fi

    PARTITION="$1"
    if [ ! "$PARTITION" ]; then
        PRINT_USAGE
        exit 1
    elif ! IS_VALID_PARTITION_NAME "$PARTITION"; then
        LOGE "\"$PARTITION\" is not a valid partition name"
        exit 1
    fi

    shift

    if [ ! "$1" ]; then
        PRINT_USAGE
        exit 1
    fi

    FILE="$1"
    while [[ "${FILE:0:1}" == "/" ]]; do
        FILE="${FILE:1}"
    done

    local FILE_PATH="$WORK_DIR"
    case "$PARTITION" in
        "system_ext")
            if $TARGET_OS_BUILD_SYSTEM_EXT_PARTITION; then
                FILE_PATH+="/system_ext"
            else
                FILE_PATH+="/system/system/system_ext"
            fi
            ;;
        *)
            FILE_PATH+="/$PARTITION"
            ;;
    esac
    FILE_PATH+="/$FILE"

    INPUT_FILE="$FILE_PATH"
    OUTPUT_PATH="$APKTOOL_DIR/$PARTITION/${FILE//system\//}"
}

PRINT_USAGE()
{
    echo "Usage: apktool d[ecode]/b[uild] [options] <partition> <file>" >&2
    echo " -f, --force : Force delete output directory" >&2
    echo " -j, --jobs : Specify the number of concurrent instances" >&2
}
# ]

ACTION=""

PREPARE_SCRIPT "$@"

if [ ! "$FRAMEWORK_TAG" ]; then
    LOGE "Work dir needs to be set up before using this script"
    exit 1
elif [ ! -f "$FRAMEWORK_DIR/1-$FRAMEWORK_TAG.apk" ]; then
    LOGW "framework-res.apk for \"$FRAMEWORK_TAG\" not found, installing"
    EVAL "apktool if -p \"$FRAMEWORK_DIR\" -t \"$FRAMEWORK_TAG\" \"$WORK_DIR/system/system/framework/framework-res.apk\"" || exit 1
fi

case "$ACTION" in
    "d" | "decode")
        DECODE
        ;;
    "b" | "build")
        BUILD
        ;;
esac

exit 0
