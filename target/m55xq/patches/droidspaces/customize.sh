# shellcheck disable=SC2034
SKIPUNZIP=1

# Bundle Droidspaces as a normal /system/app APK without re-signing so upstream
# releases can install directly over it as updates.
LOG "- Installing /system/system/app/Droidspaces/Droidspaces.apk"
ADD_TO_WORK_DIR "$MODPATH" "system" "." 0 0 755 "u:object_r:system_file:s0"
EVAL "chmod 644 \"$WORK_DIR/system/system/app/Droidspaces/Droidspaces.apk\"" || return 1

# Method A (symlink): /vendor/bin/droidspaces -> /data/local/Droidspaces/bin/droidspaces
# Allows the app to update the droidspaces binary without reflashing vendor.
LOG "- Installing Droidspaces init service, autoboot script, and symlink"
EVAL "mkdir -p \"$WORK_DIR/vendor/bin\" \"$WORK_DIR/vendor/etc/init\"" || return 1
EVAL "cp -f \"$MODPATH/vendor/etc/init/init.droidspaces.rc\" \"$WORK_DIR/vendor/etc/init/init.droidspaces.rc\"" || return 1
EVAL "cp -f \"$MODPATH/vendor/bin/droidspaces_autoboot.sh.in\" \"$WORK_DIR/vendor/bin/droidspaces_autoboot.sh\"" || return 1
EVAL "chmod 644 \"$WORK_DIR/vendor/etc/init/init.droidspaces.rc\"" || return 1
EVAL "chmod 755 \"$WORK_DIR/vendor/bin/droidspaces_autoboot.sh\"" || return 1
EVAL "ln -sf /data/local/Droidspaces/bin/droidspaces \"$WORK_DIR/vendor/bin/droidspaces\"" || return 1

SET_METADATA "vendor" "etc/init/init.droidspaces.rc" 0 0 644 "u:object_r:vendor_configs_file:s0"
SET_METADATA "vendor" "bin/droidspaces_autoboot.sh" 0 0 755 "u:object_r:droidspacesd_exec:s0"
SET_METADATA "vendor" "bin/droidspaces" 0 0 777 "u:object_r:droidspacesd_exec:s0"

# Keep runtime restorecon labels in sync with image metadata.
if ! grep -q '^/vendor/bin/droidspaces ' "$WORK_DIR/vendor/etc/selinux/vendor_file_contexts"; then
    {
        echo ""
        echo "# Droidspaces"
        echo "/vendor/bin/droidspaces u:object_r:droidspacesd_exec:s0"
        echo "/vendor/bin/droidspaces_autoboot\\.sh u:object_r:droidspacesd_exec:s0"
    } >> "$WORK_DIR/vendor/etc/selinux/vendor_file_contexts" || return 1
fi

# Patch vendor_sepolicy.cil using the target's Treble platform API version suffix
# (e.g. 32.0 -> 32_0) and vendor_file_type for droidspacesd_exec.
# ds_log_spam_fix.cil is intentionally omitted to avoid secilc domain mismatches.
CIL_VERS_RAW="$(head -n 1 "$WORK_DIR/vendor/etc/selinux/plat_sepolicy_vers.txt" | tr -d '[:space:]')"
if [ -z "$CIL_VERS_RAW" ]; then
    LOGE "Failed to read vendor plat_sepolicy_vers.txt"
    return 1
fi
CIL_VER="${CIL_VERS_RAW//./_}"

if ! grep -q "(type droidspacesd)" "$WORK_DIR/vendor/etc/selinux/vendor_sepolicy.cil"; then
    LOG "- Patching /vendor/etc/selinux/vendor_sepolicy.cil (platform API $CIL_VERS_RAW)"
    cat << EOF >> "$WORK_DIR/vendor/etc/selinux/vendor_sepolicy.cil" || return 1

; Droidspaces container runtime (Method A symlink integration)
(type droidspacesd)
(typeattributeset domain (droidspacesd))
(typepermissive droidspacesd)

(type droidspacesd_exec)
(typeattributeset exec_type (droidspacesd_exec))
(typeattributeset file_type (droidspacesd_exec))
(typeattributeset vendor_file_type (droidspacesd_exec))

; Allow init to follow /vendor/bin/droidspaces and exec /data/local/Droidspaces/bin/droidspaces
(allow init_${CIL_VER} droidspacesd_exec (lnk_file (read getattr)))
(allow init_${CIL_VER} system_data_file_${CIL_VER} (file (read getattr open execute map)))
(allow init_${CIL_VER} droidspacesd (process (transition)))
(allow init_${CIL_VER} droidspacesd (process2 (nosuid_transition)))
(allow init_${CIL_VER} droidspacesd (process (noatsecure rlimitinh siginh)))
(allow init_${CIL_VER} droidspacesd_exec (file (execute getattr open read)))

; Allow kernel to manage loop/char devices and container image files
(allow kernel_${CIL_VER} device_${CIL_VER} (blk_file (create setattr getattr unlink)))
(allow kernel_${CIL_VER} droidspacesd (fd (use)))
(allow kernel_${CIL_VER} device_${CIL_VER} (chr_file (create setattr)))
(allow kernel_${CIL_VER} system_data_file_${CIL_VER} (file (read write open getattr)))
(allow kernel_${CIL_VER} vold_data_file_${CIL_VER} (file (read write open getattr)))

; Allow servicemanager and system_server binder access to droidspacesd
(allow servicemanager_${CIL_VER} droidspacesd (binder (call transfer)))
(allow servicemanager_${CIL_VER} droidspacesd (dir (search)))
(allow servicemanager_${CIL_VER} droidspacesd (file (read getattr open)))
(allow servicemanager_${CIL_VER} droidspacesd (process (getattr)))
(allow system_server_${CIL_VER} droidspacesd (binder (call transfer)))
(allow system_server_${CIL_VER} droidspacesd (fd (use)))
(allow system_server_${CIL_VER} droidspacesd (fifo_file (write)))
EOF
fi

unset CIL_VERS_RAW CIL_VER
