require_relative '../../../../../lib/post_provision_test'

class Proftpd133cBackdoorTest < PostProvisionTest
  # The service user proftpd drops to in this (nonroot) variant. The daemon is
  # started --chuid to this user and the config's global `User` directive names
  # it, so exploiting the pre-auth backdoor lands a shell as this user, not root
  # (the sibling proftpd_133c_backdoor is the root_rwx variant). Hardcoded as
  # $deploy_user in manifests/config.pp, not a read_fact, so it is fixed here.
  SERVICE_USER = 'ftp'.freeze

  def initialize
    self.module_name = 'proftpd_133c_backdoor_nonroot'
    self.module_path = get_module_path(__FILE__)
    super
  end

  def test_module
    super
    tier(1) { test_command_succeeds('proftpd installed', 'test -x /usr/local/sbin/proftpd') }

    tier(2) do
      test_service_up
      # templates/proftpd.erb uses the organisation's domain as ServerName when
      # the scenario supplies one, and server_name only otherwise.
      if (banner_name = expected_server_name)
        test_banner(banner_name)
      end

      # Nonroot variant: proftpd must be configured to run as the non-root
      # service user, and the sibling's `User root` must be absent.
      test_command_succeeds(
        "proftpd configured to run as non-root user #{SERVICE_USER}",
        "grep -Eq '^[[:space:]]*User[[:space:]]+#{SERVICE_USER}([[:space:]]|$)' /etc/proftpd/proftpd.conf && " \
          "! grep -Eq '^[[:space:]]*User[[:space:]]+root([[:space:]]|$)' /etc/proftpd/proftpd.conf")

      if sudo_modules.empty?
        # The service user must not have sudo access, so a shell as it is not a
        # trivial route to root (checks sudo-granting groups and sudo -l).
        test_command_succeeds(
          "service user #{SERVICE_USER} has no sudo access",
          "u=#{SERVICE_USER}; " \
            "in_grp=$(id -nG \"$u\" 2>/dev/null | tr ' ' '\\n' | grep -Exc 'sudo|admin|wheel'); " \
            "listed=0; command -v sudo >/dev/null 2>&1 && " \
            "listed=$(sudo -n -l -U \"$u\" 2>/dev/null | grep -Ec '^[[:space:]]*\\('); " \
            "[ \"$in_grp\" -eq 0 ] && [ \"$listed\" -eq 0 ]")
      else
        # A sudo vulnerability on this system (e.g. sudo_root_service grants ALL
        # users a rule) is the scenario's intended escalation from this shell, so
        # sudo -l lists rules for ftp. Check what this module controls instead:
        # ftp is in no sudo-granting group and no sudoers rule names ftp itself.
        test_command_succeeds(
          "service user #{SERVICE_USER} not granted sudo by this module " \
            "(#{sudo_modules.join(', ')} on this system grants sudo separately)",
          "u=#{SERVICE_USER}; " \
            "in_grp=$(id -nG \"$u\" 2>/dev/null | tr ' ' '\\n' | grep -Exc 'sudo|admin|wheel'); " \
            "named=$(cat /etc/sudoers /etc/sudoers.d/* 2>/dev/null | grep -Ec \"^[[:space:]]*%?$u[[:space:],=]\"); " \
            "[ \"$in_grp\" -eq 0 ] && [ \"$named\" -eq 0 ]")
      end
    end

    # Tier 3: the backdoor must give RCE and, because this module declares
    # <privilege>user_rwx, land as a non-root, non-sudoer shell. expect_privilege
    # makes test_msf_exploit assert that from the sentinel's id/sudo output.
    # With a sudo vulnerability on the same system the shell is a sudoer by the
    # scenario's design, so only RCE is asserted; the tier-2 checks above still
    # prove proftpd runs as ftp and gives it no sudo of its own.
    test_msf_exploit('exploit/unix/ftp/proftpd_133c_backdoor',
                     rport: self.port,
                     expect_privilege: (sudo_modules.empty? ? 'user_rwx' : nil),
                     tier: 3)
  end

  private

  # The ServerName the template renders: the organisation's domain when the
  # scenario passes an organisation, otherwise the server_name input.
  def expected_server_name
    raw_org = self.json_inputs['organisation']&.first.to_s
    unless raw_org.strip.empty?
      domain = (JSON.parse(raw_org)['domain'] rescue nil)
      return domain.to_s.empty? ? nil : domain
    end
    self.json_inputs['server_name']&.first
  end

  # sudo* vulnerability modules (sudo_root_*, sudoedit, sudobypass, sudo_baron)
  # provisioned on this same system. 'sudo' itself is the Puppet library module
  # (utilities/unix/puppet_module/sudo), not a vulnerability, so it is left out.
  def sudo_modules
    @sudo_modules ||= Dir.glob(File.join(get_system_path, 'modules', 'sudo?*'))
                         .select { |d| File.directory?(d) }.map { |d| File.basename(d) }.sort
  end
end

Proftpd133cBackdoorTest.new.run
