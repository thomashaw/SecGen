# Body of scripts/guest-exec (run via that wrapper, which sets SECGEN_DIR, SECGEN_CONF and the
# bundler environment).
require 'json'
require File.join(ENV.fetch('SECGEN_DIR'), 'lib/helpers/proxmox_connection')

# The API hands the guest's bytes back as if they were Latin-1, so UTF-8 output arrives
# double-encoded. Undo that; leave the text alone if it doesn't fit.
def guest_text(text)
  bytes = text.encode('ISO-8859-1').force_encoding('UTF-8')
  bytes.valid_encoding? ? bytes : text
rescue Encoding::UndefinedConversionError
  text
end

def fail_with(code, message)
  $stderr.puts "guest-exec: #{message}"
  exit code
end

vm_id, cmd, timeout = ARGV
timeout ||= '60'
abort 'usage: guest-exec <vmid> <command> [timeout]' unless vm_id && cmd
abort "guest-exec: timeout must be a whole number of seconds, not #{timeout.inspect}" unless timeout =~ /\A[1-9]\d*\z/
id_node, vm_id = vm_id.include?('/') ? vm_id.split('/', 2) : [nil, vm_id] # accept "pmox01/6817491" straight from the .vagrant id file
conf = File.read(ENV.fetch('SECGEN_CONF')).split.each_slice(2).to_h
begin
  conn = Proxmox::Connection.new(conf['--proxmox-url'])
  conn.login(username: conf['--proxmoxuser'], password: conf['--proxmoxpass'])
  # get_vm_info is private in the connection class, so take the node from the id file, or look it up
  node = id_node || (conn.send(:get_vm_info, vm_id) || {})[:node]
  fail_with 125, "no VM #{vm_id} on this cluster" unless node
  r = conn.exec_qemu_guest(vm_id, node, ['sh', '-c', cmd], timeout: timeout.to_i)
rescue Proxmox::ProxmoxTaskTimeout
  fail_with 124, "no exit within #{timeout}s on VM #{vm_id}; the command is still running in the guest and its output is lost. " \
                 'Pass a longer timeout, or detach it (setsid nohup ... &) and poll.'
rescue Proxmox::ApiError::ServerError => e
  # Proxmox gives the reason (no such VM, agent not running) in the HTTP status line
  reason = e.cause.respond_to?(:response) && e.cause.response && e.cause.response.net_http_res.message
  fail_with 125, "Proxmox refused the command on VM #{vm_id} (#{node}): #{reason || 'server error'}"
rescue Proxmox::ApiError::InvalidCredentials, Proxmox::ApiError::UnauthorizedError, Proxmox::ApiError::ConnectionError => e
  fail_with 125, "Proxmox API call failed: #{e.message}"
end
print guest_text(r[:stdout])
$stderr.print guest_text(r[:stderr])
# a command killed by a signal has no exit code: report 128+N, as a shell does
code = r[:exitcode] || 128 + r[:signal].to_i
$stderr.puts "[exit #{code}#{r[:exitcode] ? '' : ", killed by signal #{r[:signal]}"}#{r[:truncated] ? ', output TRUNCATED' : ''}]"
exit code.to_i
