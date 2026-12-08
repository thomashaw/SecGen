require 'shellwords'
require_relative '../../../../../lib/post_provision_test'

class EtcdWritableJobHookTest < PostProvisionTest
  JOB_SCRIPT = '/usr/local/sbin/ops-backup-job'.freeze
  JOB_LOG    = '/var/log/ops-backup.log'.freeze
  HOOK_MARK  = 'pre-hook ok'.freeze

  def initialize
    self.module_name = 'etcd_writable_job_hook'
    self.module_path = get_module_path(__FILE__)
    super
  end

  # Inputs: key_prefix, port, strings_to_leak and leaked_filenames each drive an
  # assertion below. The etcd service's own listen_address and enable_v2 are
  # read from its final inputs, which hold what this module appended.
  def test_module
    super

    prefix    = self.json_inputs['key_prefix']&.first
    port      = self.json_inputs['port']&.first
    flag_text = (self.json_inputs['strings_to_leak'] || []).first
    filename  = (self.json_inputs['leaked_filenames'] || []).first
    flag_path = filename ? "/root/#{filename}" : nil
    etcd      = get_json_inputs('etcd')
    listens   = (etcd['listen_address'] || []).reject(&:empty?)
    v2_values = (etcd['enable_v2'] || []).map { |v| v.to_s.downcase }
    keys      = %w[schedule target pre_hook]
    base      = (prefix && port) ? "http://127.0.0.1:#{port}/v2/keys#{prefix}" : nil

    tier(1) do
      test_local_command('job script installed, root-owned',
                         "stat -c '%U:%G %a' #{JOB_SCRIPT}", 'root:root 755')
      test_local_command('timer unit exists and is enabled',
                         'systemctl is-enabled ops-backup-hook.timer', 'enabled')
      test_local_command('job runs as root',
                         'systemctl show ops-backup-hook.service -p User', 'User=root')
      if prefix && port
        test_local_command('job script reads the configured key prefix and port',
                           "grep -F 'http://127.0.0.1:#{port}/v2/keys#{prefix}' #{JOB_SCRIPT}", prefix)
      end

      # The etcd service's inputs must hold what this module asked for.
      if listens.include?('0.0.0.0')
        pass_check('etcd inputs include listen_address 0.0.0.0')
      else
        fail_check('etcd inputs include listen_address 0.0.0.0', "etcd listen_address inputs: #{listens.inspect}")
      end
      if v2_values.include?('true')
        pass_check('etcd inputs include enable_v2 true')
      else
        fail_check('etcd inputs include enable_v2 true', "etcd enable_v2 inputs: #{v2_values.inspect}")
      end
      # port is a copy of the service's; they must agree or the job points nowhere.
      if etcd['port']&.first.to_s == port.to_s
        pass_check('module port matches the etcd service port')
      else
        fail_check('module port matches the etcd service port',
                   "module port #{port.inspect}, etcd service port #{etcd['port']&.first.inspect}")
      end

      if base
        keys.each do |k|
          test_local_command("key #{prefix}/#{k} exists over the v2 API",
                             "curl -s -m 5 #{base}/#{k}", '"value"')
        end
      end

      if flag_path
        test_local_command('flag is root-only',
                           "stat -c '%U:%G %a' #{Shellwords.escape(flag_path)}", 'root:root 600')
        if flag_text
          test_local_command('flag holds the string to leak',
                             "cat #{Shellwords.escape(flag_path)}", flag_text)
        end
      end
    end

    tier(2) do
      test_service_up(port: port.to_i) if port
      test_local_command('timer is active', 'systemctl is-active ops-backup-hook.timer', 'active')
      if base
        test_local_command('pre_hook holds the default command',
                           "curl -s -m 5 #{base}/pre_hook", HOOK_MARK)
      end
      # The timer fires every minute; wait up to 100 s for a run to record the marker.
      poll = "for i in $(seq 1 50); do grep -qF #{Shellwords.escape(HOOK_MARK)} #{JOB_LOG} 2>/dev/null " \
             "&& echo HOOK_RAN && break; sleep 2; done; tail -n 5 #{JOB_LOG} 2>&1"
      out = run_vagrant_ssh(poll, timeout: 150)
      if out[:stdout].include?('HOOK_RAN')
        pass_check('job ran the default hook (marker in the job log)')
      else
        fail_check('job ran the default hook (marker in the job log)',
                   "no '#{HOOK_MARK}' in #{JOB_LOG} after 100 s",
                   evidence: "--- stdout\n#{out[:stdout]}\n--- stderr\n#{out[:stderr]}")
      end
    end

    # TODO tier 3 (exploit): hand-written — from the attacker VM, curl a PUT of a new pre_hook value that writes the root-only flag into another etcd key, then poll a GET of that key until the flag appears (within 2 minutes)
  end
end

EtcdWritableJobHookTest.new.run
