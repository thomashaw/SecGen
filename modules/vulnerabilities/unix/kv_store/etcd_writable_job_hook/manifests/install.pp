# curl fetches the key, jq pulls the value out of the v2 JSON reply.
class etcd_writable_job_hook::install {
  ensure_packages(['curl', 'jq'])
}
