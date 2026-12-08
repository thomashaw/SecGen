require 'shellwords'
require_relative '../../../../../lib/post_provision_test'

class TftpConfigLeakTest < PostProvisionTest
  def initialize
    self.module_name = 'tftp_config_leak'
    self.module_path = get_module_path(__FILE__)
    super
  end

  # Inputs, all checked: username, password and strings_to_leak (in the served
  # config, and in what TFTP returns), config_filename (the file's name),
  # directory (must equal the tftpd_hpa service's own directory, which the
  # module cannot read at Puppet time). The exposure comes from the service:
  # its address, secure and directory are read from tftpd_hpa's final inputs.
  def test_module
    super
    svc       = get_json_inputs('tftpd_hpa')
    addresses = (svc['address'] || []).reject(&:empty?)
    exposed_addr = addresses.find { |a| a =~ /\A(0\.0\.0\.0)?:\d+\z/ }
    svc_dir   = svc['directory']&.first
    directory = self.json_inputs['directory']&.first
    filename  = self.json_inputs['config_filename']&.first
    username  = self.json_inputs['username']&.first
    password  = self.json_inputs['password']&.first
    # a leaked string may span several lines (message_generator gives ASCII art); the
    # config carries it line by line, so check each non-blank line
    leaks     = (self.json_inputs['strings_to_leak'] || []).flat_map { |s| s.split("\n") }.reject { |l| l.strip.empty? }.uniq
    secure    = (svc['secure'] || []).none? { |v| v.to_s.downcase == 'false' }
    port      = (exposed_addr.to_s.split(':', 2)[1] || '69').to_i
    path      = File.join(directory.to_s, filename.to_s)
    remote_name = secure ? filename : File.join(directory.to_s, filename.to_s)

    tier(1) do
      if exposed_addr
        pass_check('tftpd_hpa address includes an exposed entry', addresses.join(', '), tier: 1)
      else
        fail_check('tftpd_hpa address includes an exposed entry', "address inputs: #{addresses.inspect}", tier: 1)
      end
      if directory == svc_dir
        pass_check('directory matches the tftpd_hpa directory', directory.to_s, tier: 1)
      else
        fail_check('directory matches the tftpd_hpa directory', "module: #{directory.inspect}, service: #{svc_dir.inspect}", tier: 1)
      end
      test_local_command('config file exists', "test -f #{Shellwords.escape(path)} && echo present", 'present')
      test_local_command('config file owned by tftp, mode 644',
                         "stat -c '%U %a' #{Shellwords.escape(path)}", 'tftp 644')
      test_local_command('config file is world-readable',
                         "stat -c %A #{Shellwords.escape(path)} | cut -c8", 'r') # o+r: the 'other' read bit
      test_local_command('config holds the privilege 15 plaintext account',
                         "grep -F #{Shellwords.escape("username #{username} privilege 15 password 0 #{password}")} #{Shellwords.escape(path)}",
                         "username #{username} privilege 15 password 0 #{password}")
      test_local_command('config holds an enable secret', "grep -E '^enable secret ' #{Shellwords.escape(path)}", 'enable secret')
      leaks.each do |s|
        test_local_command("config leaks line '#{s.strip[0, 30]}'", "grep -xF -- #{Shellwords.escape(s)} #{Shellwords.escape(path)} | head -1", s.strip)
      end
      test_local_command('tftpd-hpa active', 'systemctl is-active tftpd-hpa', 'active')
    end

    tier(2) do
      test_local_command('tftpd listening on every interface',
                         "ss -lun | grep -E '(0\\.0\\.0\\.0|\\*):#{port}\\s'", ":#{port}")
      leak_out = run_command("curl -sS --max-time 15 tftp://127.0.0.1:#{port}/#{remote_name} 2>&1")[:stdout].to_s
      if leak_out.include?("username #{username} privilege 15 password 0 #{password}") && leaks.all? { |s| leak_out.include?(s) }
        pass_check('config file is served over TFTP', "#{leak_out.bytesize} bytes returned", tier: 2)
      else
        fail_check('config file is served over TFTP', leak_out[0, 300], tier: 2)
      end

      # from the attacker VM, when the scenario has one
      label = 'attacker downloads the config over TFTP'
      if (resolved = resolve_attacker(label, nil, nil, 2))
        attacker, _ip, rhost = resolved
        out = run_on_system(attacker, "curl -sS --max-time 15 tftp://#{rhost}:#{port}/#{remote_name} 2>&1")[:stdout].to_s
        if out.include?(password.to_s)
          pass_check(label, "from #{attacker}: #{out.bytesize} bytes", tier: 2)
        else
          fail_check(label, "from #{attacker}: #{out[0, 300]}", tier: 2)
        end
      end
    end

    # Tier 3: prove the misconfiguration with the stock MSF auxiliary module.
    # run_msf_module runs it from the attacker VM (RHOSTS set automatically) and
    # returns :msf_output. The assertion below is a generic success heuristic (an
    # MSF "[+]" finding line). TODO t3-worker: tighten it to a module-specific
    # token from the msf_output_tftpbrute evidence, and add any options the module
    # needs (credentials, RPORT) from the module's json_inputs.
    tier(3) do
      aux = run_msf_module('auxiliary/scanner/tftp/tftpbrute',
                           options: {},
                           label: 'tftp_config_leak')
      next unless aux

      out = aux[:msf_output].to_s
      if out.include?('[+]')
        pass_check('tftp_config_leak proves the misconfiguration',
                   "auxiliary/scanner/tftp/tftpbrute on #{aux[:attacker]} reported a finding against #{aux[:rhost]}",
                   tier: 3)
      else
        fail_check('tftp_config_leak proves the misconfiguration',
                   'No MSF "[+]" success line in the auxiliary output; see msf_output evidence.',
                   tier: 3)
      end
    end
  end
end

TftpConfigLeakTest.new.run
