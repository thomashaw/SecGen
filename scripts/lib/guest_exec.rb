# Body of scripts/guest-exec (run via that wrapper, which sets SECGEN_DIR, SECGEN_CONF and the
# bundler environment).
require 'json'
require File.join(ENV.fetch('SECGEN_DIR'), 'lib/helpers/proxmox_connection')

vm_id, cmd, timeout = ARGV
abort 'usage: guest-exec <vmid> <command> [timeout]' unless vm_id && cmd
id_node, vm_id = vm_id.include?('/') ? vm_id.split('/', 2) : [nil, vm_id] # accept "pmox01/6817491" straight from the .vagrant id file
conf = File.read(ENV.fetch('SECGEN_CONF')).split.each_slice(2).to_h
conn = Proxmox::Connection.new(conf['--proxmox-url'])
conn.login(username: conf['--proxmoxuser'], password: conf['--proxmoxpass'])
# get_vm_info is private in the connection class, so take the node from the id file, or ask it as a last resort
node = id_node || (conn.send(:get_vm_info, vm_id) || {})[:node] || conf['--proxmox-node']
r = conn.exec_qemu_guest(vm_id, node, ['sh', '-c', cmd], timeout: (timeout || 60).to_i)
print r[:stdout]
$stderr.print r[:stderr]
$stderr.puts "[exit #{r[:exitcode]}#{r[:truncated] ? ', output TRUNCATED' : ''}]"
exit(r[:exitcode].to_i)
