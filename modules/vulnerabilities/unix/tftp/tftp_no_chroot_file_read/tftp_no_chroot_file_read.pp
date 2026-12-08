# Entry point: plant the hint file and the credential file. The required
# tftpd_hpa service (via <requires_with_params>) exposes the server, drops
# --secure and serves the application directory.
include tftp_no_chroot_file_read::config
