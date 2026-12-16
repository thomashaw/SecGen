require_relative '../../../../../lib/post_provision_test'

# Bludit 3.9.2 (CVE-2019-16113) on PHP 7.4 from Sury (php7 utility).
# tier 2 proves Bludit serves via Apache -> php-fpm and that the php2shell fix
# is present, so only CVE-2019-16113 (authenticated image upload RCE) is
# exploitable. tier 3 runs the MSF module from an attacker VM using the
# known_username/known_password inputs; with no attacker sibling it SKIPs.
class BluditTest < PostProvisionTest
  # Sury's first php7.4 build with the php2shell backport (CVE-2026-109618/109619).
  PHP2SHELL_FIXED_IN = '1:7.4.33-31'.freeze
  DOCROOT    = '/var/www/bludit-3-9-2'.freeze

  def initialize
    self.module_name = 'bludit_upload_images_exec'
    self.module_path = get_module_path(__FILE__)
    super
  end

  def test_module
    super

    tier(1) do
      test_local_command('bludit docroot exists', "test -d #{DOCROOT} && echo ok", 'ok')
      test_local_command('apache2 installed', 'dpkg -l apache2 | grep -E "^ii"', 'apache2')
      test_local_command('php7.4-fpm installed', 'dpkg -l php7.4-fpm | grep -E "^ii"', 'php7.4-fpm')
    end

    tier(2) do
      test_service_up
      # Body-match retry — curl %{http_code} is eaten by the guest-agent exec
      # path. Bludit renders a generator meta tag on every page; the site title
      # is randomised so <title>Bludit</title> never matches.
      test_local_command('bludit serves (Apache+php-fpm)',
                         "for i in $(seq 1 15); do curl -s http://127.0.0.1:#{self.port}/ | grep -q 'content=\"Bludit\"' && { echo SERVED_BLUDIT; break; }; sleep 2; done",
                         'SERVED_BLUDIT')
      test_local_command('php2shell fix present (Sury php7.4 >= 7.4.33-31)',
                         "v=$(dpkg-query -W -f='${Version}' php7.4-common); " \
                         "dpkg --compare-versions \"$v\" ge '#{PHP2SHELL_FIXED_IN}~' && echo \"FIXED $v\"", 'FIXED')
    end

    tier(3) do
      # Credentials are parameterised — read them from the module's inputs.
      username = self.json_inputs['known_username']&.first || 'admin'
      password = self.json_inputs['known_password']&.first

      if password.nil? || password.empty?
        skip_check('msf exploit (bludit_upload_images_exec)',
                   'known_password input not available; cannot authenticate',
                   tier: 3, evidence: nil)
        next
      end

      # TARGETURI is / — the Apache vhost docroot IS the Bludit app directory,
      # so the app is served from / not /bludit.
      # php/unix/cmd/generic: PHP-platform no-session payload (same as gravcms_exec).
      # AllowNoCleanup: php/unix/cmd/generic leaves uploaded PHP stubs behind;
      # without this flag MSF refuses to run the exploit.
      test_msf_exploit('exploit/linux/http/bludit_upload_images_exec',
                       rport: self.port,
                       payload: 'php/unix/cmd/generic',
                       options: {
                         'TARGETURI'       => '/',
                         'BLUDITUSER'      => username,
                         'BLUDITPASS'      => password,
                         'AllowNoCleanup'  => 'true',
                       },
                       collect: "cat #{DOCROOT}/bl-content/tmp/* 2>/dev/null",
                       tier: 3)
    end
  end
end

BluditTest.new.run
