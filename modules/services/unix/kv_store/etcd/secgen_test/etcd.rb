require 'shellwords'
require_relative '../../../../../lib/post_provision_test'

class EtcdTest < PostProvisionTest
  def initialize
    self.module_name = 'etcd'
    self.module_path = get_module_path(__FILE__)
    super
  end

  # Every read_fact is checked: port, listen_address and enable_v2.
  # listen_address and enable_v2 are shared lists that vulnerabilities append
  # to; the effective value is worked out the same way config.pp does.
  def test_module
    super
    port    = self.json_inputs['port']&.first
    listens = (self.json_inputs['listen_address'] || []).reject(&:empty?)
    listen  = listens.include?('0.0.0.0') ? '0.0.0.0' : listens.first
    v2      = (self.json_inputs['enable_v2'] || []).any? { |v| v.to_s.downcase == 'true' }
    ctl    = port ? "ETCDCTL_API=3 etcdctl --endpoints=http://127.0.0.1:#{port}" : nil

    tier(1) do
      test_local_command('etcd server installed', 'dpkg -l etcd-server | grep -E "^ii"', 'etcd-server')
      test_local_command('etcdctl installed', 'which etcdctl', 'etcdctl')
      test_local_command('etcd enabled at boot', 'systemctl is-enabled etcd', 'enabled')
      test_local_command('configured client URL',
                         'grep -E "^ETCD_LISTEN_CLIENT_URLS" /etc/default/etcd',
                         "#{listen}:#{port}") if port && listen
      v2_cmd = 'grep -c "^ETCD_ENABLE_V2=\"true\"" /etc/default/etcd; true'
      test_local_command("v2 API #{v2 ? 'enabled' : 'not enabled'} in the defaults file", v2_cmd, v2 ? '1' : '0')
    end

    tier(2) do
      test_service_up
      if ctl
        test_local_command('etcdctl put', "#{ctl} put secgen_probe secgen_value", 'OK')
        test_local_command('etcdctl get', "#{ctl} get secgen_probe --print-value-only", 'secgen_value')
      end

      # v2 API: a key written over v2 reads back when enabled; /v2/keys is 404 when not.
      if port
        base = "http://127.0.0.1:#{port}/v2/keys/secgen_v2_probe"
        if v2
          test_local_command('v2 API write and read',
                             "curl -s -m 5 -X PUT #{base} -d value=v2_value >/dev/null; curl -s -m 5 #{base}",
                             '"value":"v2_value"')
        else
          test_local_command('v2 API off', "curl -s -m 5 -o /dev/null -w '%{http_code}' #{base}", '404')
        end
      end

      if listen && port
        if listen == '0.0.0.0'
          test_local_command('listens on all interfaces', "ss -ltn | grep -E '(0\\.0\\.0\\.0|\\*):#{port}\\s'", ":#{port}")
        else
          test_local_command('listens on the configured address only',
                             "ss -ltn | grep -E ':#{port}\\s' | grep -vE '(0\\.0\\.0\\.0|\\*|\\[::\\]):#{port}\\s'",
                             "#{listen}:#{port}")
        end
      end

      # The attacker's view: refused on loopback-only, answered when exposed.
      # SKIPs when the scenario has no attacker VM or the target IP is unknown.
      if listen && port && proxmox? && attack_system && system_present?(attack_system)
        target_ip = system_ip
        if target_ip
          probe = run_on_system(attack_system, "curl -s -m 5 -o /dev/null -w '%{http_code}' http://#{target_ip}:#{port}/health; echo \" rc=$?\"")
          out = probe[:stdout].to_s
          if listen == '0.0.0.0'
            out.include?('200') ? pass_check('attacker can reach etcd when exposed') : fail_check('attacker can reach etcd when exposed', out)
          else
            out.include?('200') ? fail_check('attacker cannot reach etcd by default', out) : pass_check('attacker cannot reach etcd by default')
          end
        end
      end
    end
  end
end

EtcdTest.new.run
