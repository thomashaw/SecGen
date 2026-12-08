require 'shellwords'
require_relative '../../../../../lib/post_provision_test'

class TftpdHpaTest < PostProvisionTest
  def initialize
    self.module_name = 'tftpd_hpa'
    self.module_path = get_module_path(__FILE__)
    super
  end

  # Inputs: address (checked in the defaults file, on the wire and from another
  # host), directory (defaults file, ownership, where the fetched file lives),
  # allow_create (--create present or absent, and an upload accepted or refused),
  # secure (--secure present or absent, whether a path outside the directory
  # is served, and without it the remap rule that keeps bare names working)
  # and extra_directories (served only without --secure).
  # address, allow_create, secure and extra_directories are shared lists that
  # vulnerabilities append to; the effective value is worked out here the same
  # way config.pp does (most permissive wins).
  # The module has no port input, so the port comes from address.
  # Fetches use curl's tftp:// support, so the target needs no tftp client package.
  def test_module
    super
    addresses    = (self.json_inputs['address'] || []).reject(&:empty?)
    address      = addresses.find { |a| a =~ /\A(0\.0\.0\.0)?:/ } || addresses.first
    directory    = self.json_inputs['directory']&.first
    allow_create = (self.json_inputs['allow_create'] || []).any? { |v| v.to_s.downcase == 'true' }
    secure       = (self.json_inputs['secure'] || []).none? { |v| v.to_s.downcase == 'false' }
    extra_dirs   = (self.json_inputs['extra_directories'] || []).reject { |d| d.empty? || d == directory }.uniq
    served_dirs  = secure ? [directory] : [directory] + extra_dirs

    host, port = address.to_s.split(':', 2)
    port = (port || '69').to_i
    exposed = host.to_s.empty? || host == '0.0.0.0'
    local_host = exposed ? '127.0.0.1' : host
    nonce = "secgen_tftp_#{Time.now.to_i}_#{rand(100000)}"
    body = "tftp-#{nonce}"
    test_file = File.join(directory.to_s, nonce)
    # Clients ask for bare names in both modes: without --secure the remap rule
    # puts them under the directory. Without --secure an absolute path works
    # too. The URLs put one slash after the port and curl drops it, so an
    # absolute path (which starts with its own slash) reaches the server as is.
    map_file = '/etc/tftpd-hpa.remap'

    tier(1) do
      test_local_command('tftpd-hpa installed', 'dpkg -l tftpd-hpa | grep -E "^ii"', 'tftpd-hpa')
      test_local_command('tftpd-hpa enabled at boot', 'systemctl is-enabled tftpd-hpa', 'enabled')
      test_local_command('tftpd-hpa active', 'systemctl is-active tftpd-hpa', 'active')
      if directory
        test_local_command('tftp directory exists', "test -d #{Shellwords.escape(directory)} && echo isdir", 'isdir')
        test_local_command('tftp directory owned by tftp', "stat -c %U #{Shellwords.escape(directory)}", 'tftp')
        test_local_command('defaults file directories', 'grep -E "^TFTP_DIRECTORY=" /etc/default/tftpd-hpa', "\"#{served_dirs.join(' ')}\"")
      end
      test_local_command('defaults file address', 'grep -E "^TFTP_ADDRESS=" /etc/default/tftpd-hpa', "\"#{address}\"") if address
      secure_cmd = 'grep -E "^TFTP_OPTIONS=" /etc/default/tftpd-hpa | grep -c -- "--secure"; true'
      test_local_command("--secure #{secure ? 'present' : 'absent'}", secure_cmd, secure ? '1' : '0')
      create_cmd = 'grep -E "^TFTP_OPTIONS=" /etc/default/tftpd-hpa | grep -c -- "--create"; true'
      test_local_command("--create #{allow_create ? 'present' : 'absent'}", create_cmd, allow_create ? '1' : '0')
      map_cmd = "grep -E '^TFTP_OPTIONS=' /etc/default/tftpd-hpa | grep -c -- '--map-file #{map_file}'; true"
      test_local_command("--map-file #{secure ? 'absent' : 'present'}", map_cmd, secure ? '0' : '1')
      if secure
        test_local_command('no remap file with --secure', "test -e #{map_file} && echo present || echo absent", 'absent')
      elsif directory
        test_local_command('remap rule maps relative names into the directory', "grep -v '^#' #{map_file}", "r ^[^/] #{directory}/\\0")
      end
    end

    tier(2) do
      # udp listener on the configured address and port
      listen_pat = exposed ? "(0\\.0\\.0\\.0|\\*):#{port}\\s" : "#{Regexp.escape(host)}:#{port}\\s"
      test_local_command('tftpd listening on the configured address', "ss -lun | grep -E '#{listen_pat}'", ":#{port}")

      if directory
        run_command("printf %s #{Shellwords.escape(body)} > #{Shellwords.escape(test_file)} && chown tftp:tftp #{Shellwords.escape(test_file)} && chmod 644 #{Shellwords.escape(test_file)}")
        test_local_command('file in the directory is served over TFTP by bare name',
                           "curl -sS --max-time 15 tftp://#{local_host}:#{port}/#{nonce}", body, tier: 2)
        unless secure
          test_local_command('file in the directory is served by absolute path',
                             "curl -sS --max-time 15 tftp://#{local_host}:#{port}/#{File.join(directory, nonce)}", body, tier: 2)
        end

        # /etc/hostname is outside the directory. With --secure the chroot hides
        # it; without, it is served only if an extra directory covers it.
        outside_ok = !secure && served_dirs.any? { |d| d == '/' || '/etc/hostname'.start_with?(d.chomp('/') + '/') }
        out = run_command("curl -sS --max-time 15 tftp://#{local_host}:#{port}/#{secure ? '' : '/'}etc/hostname 2>&1; echo \"rc=$?\"")[:stdout].to_s
        served = out =~ /rc=0\s*\z/
        label = outside_ok ? 'a path under an extra directory is served' : 'a path outside the served directories is refused'
        if outside_ok == !!served
          pass_check(label, "/etc/hostname: #{out[0, 200]}", tier: 2)
        else
          fail_check(label, "secure=#{secure} dirs=#{served_dirs.join(',')}: #{out[0, 200]}", tier: 2)
        end

        # allow_create: an upload of a new file is accepted only with --create
        up = "#{nonce}_up"
        run_command("printf up > /tmp/#{up}; curl -sS --max-time 15 -T /tmp/#{up} tftp://#{local_host}:#{port}/#{up} >/dev/null 2>&1; rm -f /tmp/#{up}")
        landed = run_command("test -f #{Shellwords.escape(File.join(directory, up))} && echo present || echo absent")[:stdout].to_s
        run_command("rm -f #{Shellwords.escape(File.join(directory, up))}")
        if allow_create == landed.include?('present')
          pass_check("upload of a new file #{allow_create ? 'accepted' : 'refused'}", "landed: #{landed.strip}", tier: 2)
        else
          fail_check("upload of a new file #{allow_create ? 'accepted' : 'refused'}", "allow_create=#{allow_create} but landed: #{landed.strip}", tier: 2)
        end
      end

      # Remote reachability from the attacker VM, when the scenario has one:
      # a loopback-only address must refuse, an exposed one must serve.
      label = exposed ? 'attacker fetches the file over TFTP' : 'TFTP is not reachable from another host'
      if directory && (resolved = resolve_attacker(label, nil, nil, 2))
        attacker, _attacker_ip, rhost = resolved
        res = run_on_system(attacker, "curl -sS --max-time 15 tftp://#{rhost}:#{port}/#{nonce} 2>&1; echo \"rc=$?\"")
        out = res[:stdout].to_s
        fetched = out.include?(body)
        if exposed == fetched
          pass_check(label, "from #{attacker}: #{out[0, 200].strip}", tier: 2)
        else
          fail_check(label, "from #{attacker} (address #{address}): #{out[0, 300].strip}", tier: 2)
        end
      end

      run_command("rm -f #{Shellwords.escape(test_file)}") if directory
    end
  end
end

TftpdHpaTest.new.run
