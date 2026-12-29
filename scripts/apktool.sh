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

    # Samsung One UI 8.5 framework.jar leaves classes.dex right at the 65535
    # 16-bit DEX index ceiling (method_ids / field_ids / type_ids / non-jumbo
    # string_ids); UN1CA's hooks can push smali/ just over (e.g. 65537).
    # Spill high-level android/* subpackages into a new smali_classes<N>/ dex
    # (same BootClassLoader) proactively and retry if apktool still hits ushort overflow.
    local REBALANCE_LOG=""
    local ATTEMPT=0
    local MAX_ATTEMPTS=1
    if [[ "$FILE" == "system/framework/framework.jar" ]] && [ -d "$OUTPUT_PATH/smali" ]; then
        MAX_ATTEMPTS=8
        REBALANCE_LOG="$(mktemp)"
    fi

    while true; do
        if [[ "$FILE" == "system/framework/framework.jar" ]] && [ -d "$OUTPUT_PATH/smali" ]; then
            python3 - "$OUTPUT_PATH" "$ATTEMPT" << 'PYEOF' || exit 1
import os, re, shutil, sys

root = sys.argv[1]
force_spill = int(sys.argv[2]) > 0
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
    "android/animation",
    "android/bluetooth",
    "android/camera",
    "android/media",
    "android/nfc",
    "android/hardware",
]

CLS_RE = re.compile(r'^\.class\s+.*?\s+(L[^;]+;)', re.M)
MDEF_RE = re.compile(r'^\.method\s+.*?\s+([^\s(]+\([^)]*\)\S+)', re.M)
MINV_RE = re.compile(r'invoke-[a-z/]+\s+\{[^}]*\},\s+(L[^;]+;->[^\s(]+\([^)]*\)\S+)')
FDEF_RE = re.compile(r'^\.field\s+.*?\s+([^\s:=]+:\S+)', re.M)
FREF_RE = re.compile(r'[is](?:get|put)(?:-[a-z]+)?\s+[^,]+,\s+(?:[^,]+,\s+)?(L[^;]+;->[^\s:]+:\S+)')
TYPE_RE = re.compile(r'\b(L[A-Za-z0-9_/$]+;)')
STR_RE = re.compile(r'const-string(?:/jumbo)?\s+[vp]\d+,\s+"((?:\\.|[^"\\])*)"')

def file_counts(path):
    txt = open(path, "r", encoding="utf-8", errors="ignore").read()
    mids, fids, tids, sids = set(), set(), set(), set()
    cm = CLS_RE.search(txt)
    if cm:
        cls = cm.group(1)
        tids.add(cls)
        for m in MDEF_RE.finditer(txt):
            mids.add(f"{cls}->{m.group(1)}")
        for m in FDEF_RE.finditer(txt):
            fids.add(f"{cls}->{m.group(1)}")
    for m in MINV_RE.finditer(txt):
        mids.add(m.group(1))
    for m in FREF_RE.finditer(txt):
        fids.add(m.group(1))
    for m in TYPE_RE.finditer(txt):
        tids.add(m.group(1))
    for m in STR_RE.finditer(txt):
        sids.add(m.group(1))
    return mids, fids, tids, sids

def scan_dir(base):
    per_file = {}
    all_m, all_f, all_t, all_s = set(), set(), set(), set()
    for cur, _, files in os.walk(base):
        for fn in files:
            if fn.endswith(".smali"):
                fp = os.path.join(cur, fn)
                c = file_counts(fp)
                per_file[fp] = c
                all_m.update(c[0])
                all_f.update(c[1])
                all_t.update(c[2])
                all_s.update(c[3])
    return per_file, all_m, all_f, all_t, all_s

def totals(per_file):
    am, af, at, as_ = set(), set(), set(), set()
    for m, f, t, s in per_file.values():
        am.update(m)
        af.update(f)
        at.update(t)
        as_.update(s)
    return len(am), len(af), len(at), len(as_)

per_file, all_m, all_f, all_t, all_s = scan_dir(smali_dir)
bm, bf, bt, bs = len(all_m), len(all_f), len(all_t), len(all_s)
print(f"framework.jar smali/ counts (attempt {sys.argv[2]}): method_ids={bm} field_ids={bf} type_ids={bt} string_ids={bs}", flush=True)

need_spill = force_spill or max(bm, bf, bt) > TARGET_LIMIT
if not need_spill:
    sys.exit(0)

max_idx = 1
for entry in os.listdir(root):
    m = re.match(r'^smali_classes(\d+)$', entry)
    if m and os.path.isdir(os.path.join(root, entry)):
        max_idx = max(max_idx, int(m.group(1)))
# Reuse smali_classes<max_idx> if we created it on a prior retry attempt and it still has room.
dest_idx = max_idx + 1
if force_spill and max_idx >= 7:
    dest_idx = max_idx
dest_dex = os.path.join(root, f"smali_classes{dest_idx}")
os.makedirs(dest_dex, exist_ok=True)
_, dm, df, dt, ds = scan_dir(dest_dex)

moved = 0
for sub in PREFERRED_SUBPKGS:
    cm, cf, ct, cs = totals(per_file)
    if not (force_spill and moved == 0) and max(cm, cf, ct) <= TARGET_LIMIT:
        break
    src_sub = os.path.join(smali_dir, sub)
    if not os.path.isdir(src_sub):
        continue
    sub_files = [fp for fp in per_file if fp.startswith(src_sub + os.sep)]
    if not sub_files:
        continue
    sm, sf, st, ss = set(), set(), set(), set()
    for fp in sub_files:
        m, f, t, s = per_file[fp]
        sm.update(m); sf.update(f); st.update(t); ss.update(s)
    # Keep destination dex safely below 65535 on every table too.
    if max(len(dm | sm), len(df | sf), len(dt | st)) > 55000:
        dest_idx += 1
        dest_dex = os.path.join(root, f"smali_classes{dest_idx}")
        os.makedirs(dest_dex, exist_ok=True)
        dm, df, dt, ds = set(), set(), set(), set()
    dst_sub = os.path.join(dest_dex, sub)
    os.makedirs(os.path.dirname(dst_sub), exist_ok=True)
    shutil.move(src_sub, dst_sub)
    for fp in sub_files:
        del per_file[fp]
    dm.update(sm); df.update(sf); dt.update(st); ds.update(ss)
    moved += 1
    nm, nf, nt, ns = totals(per_file)
    print(f"Moved {sub} ({len(sub_files)} files) -> {os.path.basename(dest_dex)}/; smali/: m={nm} f={nf} t={nt} s={ns}", flush=True)
    if force_spill and max(nm, nf, nt) <= TARGET_LIMIT:
        break

if moved == 0:
    raise RuntimeError("No remaining PREFERRED_SUBPKGS left in framework.jar/smali/ to spill!")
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
                LOGW "apktool hit 16-bit DEX index overflow on framework.jar; spilling another subpackage (attempt $ATTEMPT/$MAX_ATTEMPTS)"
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
