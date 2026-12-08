require 'shellwords'
require_relative '../../../../../lib/post_provision_test'

class TftpNoChrootFileReadTest < PostProvisionTest
  def initialize
    self.module_name = 'tftp_no_chroot_file_read'
    self.module_path = get_module_path(__FILE__)
    super
  end

  # Inputs: app_directory (where the credential file lives, and an entry the
  # service must serve), username, password and strings_to_leak (all must be in
  # the credential file) and directory (where the hint file goes; must equal the
  # tftpd_hpa service's own directory).
  # The server settings this module sets (address, secure, extra_directories)
  # are shared with the tftpd_hpa service, so the final values are read from the
  # service's json_inputs, not from this module's.
  # Without --secure every request must be an absolute path, including the hint.
  # Fetches use curl's tftp:// support, so the target needs no tftp client package.
  def test_module
    super
    app_dir   = self.json_inputs['app_directory']&.first
    username  = self.json_inputs['username']&.first
    password  = self.json_inputs['password']&.first
    leaks     = (self.json_inputs['strings_to_leak'] || []).reject(&:empty?)
    directory = self.json_inputs['directory']&.first
    skip!('app_directory or directory input missing') unless app_dir && directory

    conf_file = "#{app_dir}/etc/backup.conf"
    hint_file = "#{directory}/README.txt"

    svc        = get_json_inputs('tftpd_hpa')
    svc_dir    = svc['directory']&.first
    addresses  = (svc['address'] || []).reject(&:empty?)
    address    = addresses.find { |a| a =~ /\A(0\.0\.0\.0)?:/ } || addresses.first
    secure_off = (svc['secure'] || []).any? { |v| v.to_s.downcase == 'false' }
    extra_dirs = (svc['extra_directories'] || []).reject(&:empty?)
    host, port = address.to_s.split(':', 2)
    port       = (port || '69').to_i
    exposed    = host.to_s.empty? || host == '0.0.0.0'
    local_host = exposed ? '127.0.0.1' : host
    # An absolute path in a tftp:// URL needs a double slash (curl drops the first).
    fetch = ->(path) { "curl -sS --max-time 15 tftp://#{local_host}:#{port}//#{path.sub(%r{\A/}, '')}" }

    tier(1) do
      # The hint and the credential file, with modes tftpd-hpa (user tftp) can read
      test_local_command('hint file mode', "stat -c %a #{Shellwords.escape(hint_file)}", '644')
      test_local_command('hint file names the credential file path', "cat #{Shellwords.escape(hint_file)}", conf_file)
      test_local_command('credential file mode', "stat -c %a #{Shellwords.escape(conf_file)}", '644')
      test_local_command('application directory searchable by others', "stat -c %a #{Shellwords.escape(app_dir)}", '755')
      test_local_command('credential file holds the username', "cat #{Shellwords.escape(conf_file)}", "username = #{username}") if username
      test_local_command('credential file holds the password', "cat #{Shellwords.escape(conf_file)}", "password = #{password}") if password
      leaks.each_with_index do |s, i|
        test_local_command("credential file holds strings_to_leak[#{i}]", "cat #{Shellwords.escape(conf_file)}", s)
      end

      # The service must have received what this module set
      if directory == svc_dir
        pass_check('directory matches the tftpd_hpa service directory', directory)
      else
        fail_check('directory matches the tftpd_hpa service directory', "module: #{directory.inspect}, service: #{svc_dir.inspect}")
      end
      if secure_off
        pass_check('service secure input includes false')
      else
        fail_check('service secure input includes false', "secure=#{svc['secure'].inspect}")
      end
      if extra_dirs.include?(app_dir)
        pass_check('service extra_directories includes app_directory', extra_dirs.join(','))
      else
        fail_check('service extra_directories includes app_directory', "extra_directories=#{extra_dirs.inspect}, app_directory=#{app_dir}")
      end
      test_local_command('defaults file has no --secure',
                         'grep -E "^TFTP_OPTIONS=" /etc/default/tftpd-hpa | grep -c -- "--secure"; true', '0')
      test_local_command('defaults file serves the application directory',
                         'grep -E "^TFTP_DIRECTORY=" /etc/default/tftpd-hpa', app_dir)
    end

    tier(2) do
      test_local_command('tftpd-hpa active', 'systemctl is-active tftpd-hpa', 'active')
      if exposed
        pass_check('service listens on every interface', address)
      else
        fail_check('service listens on every interface', "address resolved to #{address.inspect}; this module appends 0.0.0.0:69")
      end
      test_local_command('tftpd listening', "ss -lun | grep -E '(0\\.0\\.0\\.0|\\*):#{port}\\s'", ":#{port}")

      # Without --secure tftpd-hpa refuses relative names ("Only absolute
      # filenames allowed"), so the hint is fetched by its absolute path too.
      test_local_command('hint file served by absolute path', fetch.call(hint_file), conf_file, tier: 2)
      # The credential file is outside the TFTP directory, served by absolute path
      test_local_command('credential file served by absolute path', fetch.call(conf_file), "username = #{username}", tier: 2) if username
      test_local_command('password served by absolute path', fetch.call(conf_file), "password = #{password}", tier: 2) if password
      leaks.each_with_index do |s, i|
        test_local_command("strings_to_leak[#{i}] served by absolute path", fetch.call(conf_file), s, tier: 2)
      end

      # tftpd-hpa serves only o+r files, so /etc/shadow stays out of reach (intended)
      out = run_command("#{fetch.call('/etc/shadow')} 2>&1; echo \"rc=$?\"")[:stdout].to_s
      if out =~ /rc=0\s*\z/ && out.include?('root:')
        fail_check('/etc/shadow is not served', out[0, 200], tier: 2)
      else
        pass_check('/etc/shadow is not served', out[0, 200].strip, tier: 2)
      end
    end

    # TODO tier 3 (exploit): hand-written — attacker VM fetches the hint by absolute path (directory + /README.txt; relative names are refused without --secure), parses the absolute path from it, fetches that path over TFTP and checks the password and strings_to_leak
  end
end

TftpNoChrootFileReadTest.new.run
