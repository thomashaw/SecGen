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
    # Students ask for the bare name. That works with or without --secure (another
    # vulnerability may turn it off): tftpd_hpa then remaps relative names into
    # its directory. Without --secure the absolute path is served as well.
    remote_name = filename.to_s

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
      unless secure
        abs_out = run_command("curl -sS --max-time 15 tftp://127.0.0.1:#{port}/#{path} 2>&1")[:stdout].to_s
        if abs_out.include?("username #{username} privilege 15 password 0 #{password}")
          pass_check('config file is served by absolute path (no --secure)', "#{abs_out.bytesize} bytes returned", tier: 2)
        else
          fail_check('config file is served by absolute path (no --secure)', abs_out[0, 300], tier: 2)
        end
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

    # Tier 3: the stock MSF scanner, run from the attacker VM, must find this
    # deployment's config file on the target. The scanner reports only file names
    # (never content), so the check is that it names the configured file and the
    # target host, and does not name a decoy that does not exist. It is given its
    # own dictionary (the configured name plus the decoy) so the check holds for
    # any config_filename, not only names in Metasploit's stock wordlist.
    tier(3) do
      name = 'tftpbrute finds the configured config file'
      resolved = resolve_attacker(name, nil, nil, 3)
      next unless resolved
      attacker, _attacker_ip, rhost = resolved

      # A student runs the scanner with its stock wordlist, so the configured name
      # must be in that list (the metadata asks authors to pick one from it).
      stock_name = 'config_filename is in the stock tftpbrute wordlist'
      stock = run_on_system(attacker,
                            "f=/usr/share/metasploit-framework/data/wordlists/tftp.txt; " \
                            "[ -f \"$f\" ] || f=$(find / -xdev -path '*/data/wordlists/tftp.txt' 2>/dev/null | head -1); " \
                            "[ -n \"$f\" ] || { echo NO_LIST; exit 0; }; " \
                            "grep -qxF -- #{Shellwords.escape(filename.to_s)} \"$f\" && echo IN_LIST \"$f\" || echo NOT_IN_LIST \"$f\"")
      stock_out = stock[:stdout].to_s
      if stock_out.include?('NOT_IN_LIST')
        fail_check(stock_name, "#{filename} is not in #{stock_out.split.last}, so the scanner's defaults will not find it", tier: 3)
      elsif stock_out.include?('IN_LIST')
        pass_check(stock_name, "#{filename} is in #{stock_out.split.last} on #{attacker}", tier: 3)
      else
        fail_check(stock_name, "could not find the stock wordlist on #{attacker} (#{stock_out.strip[0, 200].inspect})", tier: 3)
      end

      decoy = "secgen-absent-#{rand(36**8).to_s(36)}.cfg"
      dict = "/tmp/secgen_tftpbrute_#{rand(36**8).to_s(36)}.txt"
      run_on_system(attacker, "printf '%s\\n%s\\n' #{Shellwords.escape(remote_name.to_s)} #{Shellwords.escape(decoy)} > #{dict}")
      aux = run_msf_module('auxiliary/scanner/tftp/tftpbrute',
                           attacker: attacker, rhost: rhost,
                           options: { 'RPORT' => port, 'DICTIONARY' => dict },
                           label: name)
      run_on_system(attacker, "rm -f #{dict}")
      next unless aux

      out = aux[:msf_output].to_s.gsub(/\e\[[0-9;?]*[A-Za-z]/, '')
      reported = lambda do |file|
        word = /(?<![^\s'"])#{Regexp.escape(file)}(?![^\s'"])/
        out.lines.any? { |l| l.include?('[+]') && l.include?(rhost) && l =~ word }
      end
      found = reported.call(remote_name.to_s)
      decoy_found = reported.call(decoy)
      if found && !decoy_found
        pass_check(name, "from #{attacker}: #{remote_name} reported on #{rhost}:#{port}, decoy not reported", tier: 3)
      elsif decoy_found
        fail_check(name, "the scanner also reported the non-existent decoy #{decoy}, so its findings prove nothing. See the msf_output evidence.", tier: 3)
      else
        fail_check(name, "no finding line naming #{remote_name} on #{rhost}. See the msf_output evidence.", tier: 3)
      end
    end
  end
end

TftpConfigLeakTest.new.run
