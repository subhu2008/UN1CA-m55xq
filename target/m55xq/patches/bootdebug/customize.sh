# Persistent rotating logcat logger for diagnosing issues during daily testing.
# Logs are saved to /data/local/tmp/un1ca_logs/logcat.txt (up to 4 x 16 MB rotated files).

LOG "- Installing /system/system/etc/init/un1ca_logger.rc"
cat > "$WORK_DIR/system/system/etc/init/un1ca_logger.rc" << 'EOF'
on post-fs-data
    mkdir /data/local/tmp/un1ca_logs 0777 shell shell
    start un1ca_logcat

service un1ca_logcat /system/bin/sh -c "while true; do /system/bin/logcat -b all -v threadtime -f /data/local/tmp/un1ca_logs/logcat.txt -r 16384 -n 4 sscrpcd:S audioadsprpcd:S DMABUFHEAPS:S FactoryHal:S hwservicemanager:S Kumiho-Kumiho:S qcc_file_hidl:S 2>>/data/local/tmp/un1ca_logs/err.txt; sleep 2; done"
    user shell
    group shell log readproc
    seclabel u:r:shell:s0
    oneshot
    disabled
EOF
SET_METADATA "system" "system/etc/init/un1ca_logger.rc" 0 0 644 "u:object_r:system_file:s0"
