# Disabled for daily builds: /data/local/tmp/un1ca_logs/ is not created on
# current builds, leaving un1ca_logcat respawning every 2s. Re-enable when
# actively debugging boot issues.
LOG "- Skipping un1ca_logger.rc (disabled for daily performance)"
return 0
