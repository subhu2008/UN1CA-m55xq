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

    # Samsung One UI 8.5 framework.jar leaves multiple dexes right at the 65535
    # 16-bit DEX index ceiling (method_ids / field_ids / type_ids / non-jumbo
    # string_ids); UN1CA's hooks push smali/ and smali_classes6/ just over.
    # Proactively spill safe high-level subpackages into a new smali_classes<N>/
    # dex (same BootClassLoader) and parse the exact failing folder on retry if
    # apktool still reports "Could not smali folder: <dir>" with ushort overflow.
    local REBALANCE_LOG=""
    local TARGET_FOLDER=""
    local ATTEMPT=0
    local MAX_ATTEMPTS=1
    if [[ "$FILE" == "system/framework/framework.jar" ]] && [ -d "$OUTPUT_PATH/smali" ]; then
        MAX_ATTEMPTS=16
        REBALANCE_LOG="$(mktemp)"
    fi

    while true; do
        if [[ "$FILE" == "system/framework/framework.jar" ]] && [ -d "$OUTPUT_PATH/smali" ]; then
            python3 - "$OUTPUT_PATH" "$ATTEMPT" "$TARGET_FOLDER" << 'PYEOF' || exit 1
import os, re, shutil, sys

root = sys.argv[1]
attempt = int(sys.argv[2])
target_folder = sys.argv[3] or "smali"
force_spill = attempt > 0

# Known safe high-level packages to spill out of smali/ (classes.dex).
# Run 52567168049 confirmed moving these 7 packages cleared smali/ overflow.
PROACTIVE_SMALI_SPILLS = [
    "android/bluetooth",
    "android/companion",
    "android/accessibilityservice",
    "android/accounts",
    "android/animation",
    "android/gesture",
    "android/adservices",
]
FALLBACK_SMALI_SPILLS = [
    "android/printservice",
    "android/print",
    "android/speech",
    "android/transition",
    "android/webkit",
    "android/telecom",
    "android/camera",
    "android/media",
    "android/nfc",
    "android/hardware",
]

CLS_RE = re.compile(r'^\.class\s+.*?\s+(L[^;]+;)', re.M)
MDEF_RE = re.compile(r'^\.method\s+.*?\s+([^\s(]+\([^)]*\)\S+)', re.M)
MINV_RE = re.compile(r'invoke-[a-z/]+\s+\{[^}]*\},\s+(\[?[L\[][^;]*;|\[[ZBCSIJFD])->([^\s(]+\([^)]*\)\S+)')
FDEF_RE = re.compile(r'^\.field\s+.*?\s+([^\s:=]+:\S+)', re.M)
FREF_RE = re.compile(r'[is](?:get|put)(?:-[a-z]+)?\s+[^,]+,\s+(?:[^,]+,\s+)?(L[^;]+;->[^\s:]+:\S+)')

def file_counts(path):
    txt = open(path, "r", encoding="utf-8", errors="ignore").read()
    mids, fids = set(), set()
    cm = CLS_RE.search(txt)
    if cm:
        cls = cm.group(1)
        for m in MDEF_RE.finditer(txt):
            mids.add(f"{cls}->{m.group(1)}")
        for m in FDEF_RE.finditer(txt):
            fids.add(f"{cls}->{m.group(1)}")
    for m in MINV_RE.finditer(txt):
        mids.add(f"{m.group(1)}->{m.group(2)}")
    for m in FREF_RE.finditer(txt):
        fids.add(m.group(1))
    return mids, fids

def dir_counts(base):
    mids, fids, count = set(), set(), 0
    for cur, _, files in os.walk(base):
        for fn in files:
            if fn.endswith(".smali"):
                count += 1
                m, f = file_counts(os.path.join(cur, fn))
                mids.update(m)
                fids.update(f)
    return len(mids), len(fids), count

def get_dest_dex():
    max_idx = 1
    for entry in os.listdir(root):
        m = re.match(r'^smali_classes(\d+)$', entry)
        if m and os.path.isdir(os.path.join(root, entry)):
            max_idx = max(max_idx, int(m.group(1)))
    # Reuse the spill dex (smali_classes7+) while it has plenty of headroom.
    if max_idx >= 7:
        dest = os.path.join(root, f"smali_classes{max_idx}")
        dm, df, _ = dir_counts(dest)
        if max(dm, df) < 45000:
            return dest
    dest = os.path.join(root, f"smali_classes{max_idx + 1}")
    os.makedirs(dest, exist_ok=True)
    return dest

def move_subpkg(src_base, rel_sub, dest_dex):
    src_sub = os.path.join(src_base, rel_sub)
    if not os.path.isdir(src_sub):
        return False
    dst_sub = os.path.join(dest_dex, rel_sub)
    os.makedirs(os.path.dirname(dst_sub), exist_ok=True)
    if os.path.exists(dst_sub):
        for cur, _, files in os.walk(src_sub):
            for fn in files:
                sp = os.path.join(cur, fn)
                rp = os.path.relpath(sp, src_sub)
                dp = os.path.join(dst_sub, rp)
                os.makedirs(os.path.dirname(dp), exist_ok=True)
                shutil.move(sp, dp)
        shutil.rmtree(src_sub)
    else:
        shutil.move(src_sub, dst_sub)
    print(f"Moved {os.path.basename(src_base)}/{rel_sub} -> {os.path.basename(dest_dex)}/{rel_sub}", flush=True)
    return True

def pick_fallback_subpkg(src_base):
    # Prefer io/mesalabs/unica first (UN1CA's own hook classes), then pick a
    # medium-sized leaf package (20..600 files) under com/samsung or com/android.
    candidates = []
    if os.path.isdir(os.path.join(src_base, "io/mesalabs/unica")):
        return "io/mesalabs/unica"
    for prefix in ("com/samsung/android", "com/android", "android"):
        pdir = os.path.join(src_base, prefix)
        if not os.path.isdir(pdir):
            continue
        for name in sorted(os.listdir(pdir)):
            full = os.path.join(pdir, name)
            if not os.path.isdir(full):
                continue
            rel = f"{prefix}/{name}"
            if rel in ("android/app", "android/content", "android/os", "android/util", "android/view", "android/widget", "android/graphics", "com/android/internal"):
                continue
            nfiles = sum(1 for _, _, fs in os.walk(full) for f in fs if f.endswith(".smali"))
            if 10 <= nfiles <= 600:
                candidates.append((nfiles, rel))
    if not candidates:
        return None
    # Pick a solid mid-sized package (largest under 600) so one spill clears overflow.
    candidates.sort(reverse=True)
    return candidates[0][1]

dest_dex = get_dest_dex()
moved = 0

if not force_spill:
    # Attempt 0: proactively spill the known smali/ set + io/mesalabs/unica from smali_classes6.
    smali_dir = os.path.join(root, "smali")
    for sub in PROACTIVE_SMALI_SPILLS:
        if move_subpkg(smali_dir, sub, dest_dex):
            moved += 1
    c6_dir = os.path.join(root, "smali_classes6")
    if os.path.isdir(c6_dir):
        if move_subpkg(c6_dir, "io/mesalabs/unica", dest_dex):
            moved += 1
    sm, sf, sc = dir_counts(smali_dir)
    dm, df, dc = dir_counts(dest_dex)
    print(f"Proactive rebalance (moved={moved}): smali/ m={sm} f={sf} ({sc} files); {os.path.basename(dest_dex)}/ m={dm} f={df} ({dc} files)", flush=True)
    sys.exit(0)

# Retry spill targeting the exact folder apktool reported.
src_base = os.path.join(root, target_folder)
if not os.path.isdir(src_base):
    raise RuntimeError(f"Overflow target folder not found: {target_folder}")

if target_folder == "smali":
    for sub in PROACTIVE_SMALI_SPILLS + FALLBACK_SMALI_SPILLS:
        if move_subpkg(src_base, sub, dest_dex):
            moved += 1
            break
if moved == 0:
    sub = pick_fallback_subpkg(src_base)
    if not sub:
        raise RuntimeError(f"No remaining subpackages to spill from {target_folder}")
    move_subpkg(src_base, sub, dest_dex)
    moved += 1

sm, sf, sc = dir_counts(src_base)
dm, df, dc = dir_counts(dest_dex)
print(f"Retry rebalance ({target_folder}): m={sm} f={sf} ({sc} files); {os.path.basename(dest_dex)}/ m={dm} f={df} ({dc} files)", flush=True)
PYEOF
        fi

        # Copy original META-INF
        mkdir -p "$OUTPUT_PATH/build/apk"
        cp -a "$OUTPUT_PATH/original/META-INF" "$OUTPUT_PATH/build/apk/META-INF"

        # Build APK with --shorten-resource-paths (https://developer.android.com/tools/aapt2#optimize_options)
        if [ -n "$REBALANCE_LOG" ]; then
            if EVAL "apktool -JXmx${HEAP_SIZE}m b -j \"$THREAD_COUNT\" -p \"$FRAMEWORK_DIR\" -srp \"$OUTPUT_PATH\"" > "$REBALANCE_LOG" 2>&1; then
                rm -f "$REBALANCE_LOG"
                break
            fi
            cat "$REBALANCE_LOG" >&2
            ATTEMPT=$((ATTEMPT + 1))
            if [ "$ATTEMPT" -lt "$MAX_ATTEMPTS" ] && grep -q "Unsigned short value out of range" "$REBALANCE_LOG"; then
                TARGET_FOLDER="$(sed -n 's/.*Could not smali folder: \(smali[^ ]*\).*/\1/p' "$REBALANCE_LOG" | tail -n 1)"
                [ -n "$TARGET_FOLDER" ] || TARGET_FOLDER="smali"
                LOGW "apktool hit 16-bit DEX index overflow on framework.jar ($TARGET_FOLDER); spilling another subpackage (attempt $ATTEMPT/$MAX_ATTEMPTS)"
                rm -rf "$OUTPUT_PATH/build" "$OUTPUT_PATH/dist"
                continue
            fi
            rm -f "$REBALANCE_LOG"
            exit 1
        else
            EVAL "apktool -JXmx${HEAP_SIZE}m b -j \"$THREAD_COUNT\" -p \"$FRAMEWORK_DIR\" -srp \"$OUTPUT_PATH\"" || exit 1
            break
        fi
    done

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
