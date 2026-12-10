# Entry point: seed an "ops" tree in the required etcd service and add a root
# timer that runs one of its values as a command.
include etcd_writable_job_hook::install
include etcd_writable_job_hook::config
