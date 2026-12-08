require_relative '../../../../../lib/post_provision_test'
require 'shellwords'
require 'json'

class EtcdUnauthSecretsTest < PostProvisionTest
  def initialize
    self.module_name = 'etcd_unauth_secrets'
    self.module_path = get_module_path(__FILE__)
    super
  end

  def assert_that(name, cond, detail = nil)
    cond ? pass_check(name) : fail_check(name, detail)
  end

  # Inputs and how each is covered:
  #   app_name, username, password, strings_to_leak - each key is read back over /v2/keys.
  #   port - must equal the etcd service's port (the service's own inputs are
  #          the source of truth; this module's copy only seeds over that port).
  # The exposure (0.0.0.0, enable_v2) comes from the etcd service via
  # requires_with_params, so its final inputs are read with get_json_inputs('etcd').
  def test_module
    super
    etcd      = get_json_inputs('etcd')
    svc_port  = etcd['port']&.first
    port      = self.json_inputs['port']&.first
    app       = self.json_inputs['app_name']&.first
    username  = self.json_inputs['username']&.first
    password  = self.json_inputs['password']&.first
    strings   = (self.json_inputs['strings_to_leak'] || []).reject(&:empty?)
    listens   = (etcd['listen_address'] || [])
    v2s       = (etcd['enable_v2'] || []).map { |v| v.to_s.downcase }
    base      = "http://127.0.0.1:#{svc_port}/v2/keys/apps/#{app}"

    tier(1) do
      assert_that('etcd service inputs found', !etcd.empty?, 'no json_inputs for the etcd service on this system')
      assert_that("module port #{port} equals the etcd service port #{svc_port}", port == svc_port, "module #{port.inspect}, service #{svc_port.inspect}")
      assert_that('etcd listen_address includes 0.0.0.0', listens.include?('0.0.0.0'), "got #{listens.inspect}")
      assert_that('etcd enable_v2 includes true', v2s.include?('true'), "got #{v2s.inspect}")
      test_local_command('client URL listens on 0.0.0.0', 'grep -E "^ETCD_LISTEN_CLIENT_URLS" /etc/default/etcd', "http://0.0.0.0:#{svc_port}")
      test_local_command('ETCD_ENABLE_V2 set in the defaults file', 'grep -E "^ETCD_ENABLE_V2" /etc/default/etcd', 'ETCD_ENABLE_V2="true"')
    end

    tier(2) do
      test_service_up(port: svc_port.to_i)
      test_local_command('etcd bound to all interfaces', "ss -ltn | grep -E '(0\\.0\\.0\\.0|\\*):#{svc_port}\\s'", ":#{svc_port}")
      test_local_command('db password readable over /v2/keys with no credentials',
                         "curl -s -m 5 #{base}/db/password", "\"value\":#{JSON.generate(password)}") if password
      test_local_command('db username readable over /v2/keys',
                         "curl -s -m 5 #{base}/db/username", "\"value\":#{JSON.generate(username)}") if username
      strings.each_with_index do |s, i|
        key = i.zero? ? 'flag' : "flag_#{i + 1}"
        test_local_command("#{key} readable over /v2/keys", "curl -s -m 5 #{base}/#{key}", "\"value\":#{JSON.generate(s)}")
      end
      test_local_command('recursive listing returns the whole tree',
                         "curl -s -m 5 'http://127.0.0.1:#{svc_port}/v2/keys/?recursive=true'", "/apps/#{app}/db/password")

      # The attacker's view. SKIPs when there is no attacker VM or target IP.
      if proxmox? && attack_system && system_present?(attack_system) && (target_ip = system_ip)
        out = run_on_system(attack_system, "curl -s -m 8 'http://#{target_ip}:#{svc_port}/v2/keys/?recursive=true'")[:stdout].to_s
        if password && out.include?(password)
          pass_check('attacker can dump the keys without credentials')
        else
          fail_check('attacker can dump the keys without credentials', out[0, 300])
        end
      end
    end

    # Tier 3: the stock MSF scanner, run from the attacker VM against the etcd
    # service's port, must dump this deployment's secrets. On a finding it prints
    # the target (host:port) and the whole key tree, re-encoded as pretty JSON, so
    # each seeded key must appear with its seeded value next to it. Values are
    # compared JSON-encoded, as the scanner prints them.
    tier(3) do
      name = 'open_key_scanner dumps the seeded secrets'
      aux = run_msf_module('auxiliary/scanner/etcd/open_key_scanner',
                           options: { 'RPORT' => svc_port },
                           label: name)
      next unless aux

      out = aux[:msf_output].to_s.gsub(/\e\[[0-9;?]*[A-Za-z]/, '')
      expected = {}
      expected['db/password'] = password if password
      expected['db/username'] = username if username
      strings.each_with_index { |s, i| expected[i.zero? ? 'flag' : "flag_#{i + 1}"] = s }

      missing = []
      missing << "finding line for #{aux[:rhost]}:#{svc_port}" unless
        out.lines.any? { |l| l.include?('[+]') && l.include?("#{aux[:rhost]}:#{svc_port}") }
      expected.each do |key, value|
        pair = /"key":\s*#{Regexp.escape(JSON.generate("/apps/#{app}/#{key}"))},\s*"value":\s*#{Regexp.escape(JSON.generate(value))}/
        missing << "/apps/#{app}/#{key} with its seeded value" unless out =~ pair
      end

      if expected.empty?
        fail_check(name, 'no seeded secrets in json_inputs to look for', tier: 3)
      elsif missing.empty?
        pass_check(name, "from #{aux[:attacker]}: #{expected.size} seeded keys and values reported for #{aux[:rhost]}:#{svc_port}", tier: 3)
      else
        fail_check(name, "scanner output lacks: #{missing.join('; ')}. See the msf_output evidence.", tier: 3)
      end
    end
  end
end

EtcdUnauthSecretsTest.new.run
