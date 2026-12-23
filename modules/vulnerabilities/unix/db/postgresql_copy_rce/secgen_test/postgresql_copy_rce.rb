require_relative '../../../../../lib/post_provision_test'
require 'shellwords'

class PostgresqlCopyRceTest < PostProvisionTest
  def initialize
    self.module_name = 'postgresql_copy_rce'
    self.module_path = get_module_path(__FILE__)
    super
  end

  # read_facts: username, password and port, all checked below. The listener, the
  # network pg_hba rule (md5, from remote_users) and the port the checks use
  # belong to the postgresql service, whose final inputs are read here.
  def test_module
    super
    user   = self.json_inputs['username']&.first    || 'postgres'
    pass   = self.json_inputs['password']&.first     || 'postgres'
    method = 'md5'
    port   = (get_json_inputs('postgresql')['port']&.first || 5432).to_i
    hba    = '/etc/postgresql/15/main/pg_hba.conf'

    tier(1) do
      # port is a copy of the service's; they must agree or the setup ran elsewhere.
      if self.json_inputs['port']&.first.to_i == port
        pass_check('module port matches the postgresql service port')
      else
        fail_check('module port matches the postgresql service port',
                   "module #{self.json_inputs['port']&.first.inspect}, service #{port}")
      end
      test_local_command('postgresql server installed', 'dpkg -l postgresql-15 | grep -E "^ii"', 'postgresql-15')
      test_local_command('cluster opened to the network', "runuser -u postgres -- psql -p #{port} -tAc 'SHOW listen_addresses'", '*')
      test_local_command('pg_hba allows the superuser from any host',
                         "grep -E '^host\\s+all\\s+#{Regexp.escape(user)}\\s+0\\.0\\.0\\.0/0\\s+#{Regexp.escape(method)}' #{hba}",
                         user)
      test_local_command('role exists and is a superuser',
                         "runuser -u postgres -- psql -p #{port} -tAc \"select rolsuper from pg_roles where rolname = '#{user}'\"",
                         't')
    end

    tier(2) do
      # listen_addresses '*' binds every interface, so the cluster is reachable
      # off loopback (how the attacker VM reaches it at tier 3).
      test_local_command('cluster listening on all interfaces', 'ss -ltn', "0.0.0.0:#{port}")

      psql = "PGPASSWORD=#{Shellwords.escape(pass)} psql -h 127.0.0.1 -p #{port} -U #{Shellwords.escape(user)} -d template1 -tA"
      test_local_command('weak superuser credential accepted over TCP',
                         "#{psql} -c 'select current_user'", user)
      test_local_command('authenticated role has superuser rights',
                         "#{psql} -c 'select usesuper from pg_user where usename = current_user'", 't')

      # A wrong password must be refused (psql exits 2), unless auth is 'trust'.
      unless method == 'trust'
        bad = "PGPASSWORD=wrong-#{Shellwords.escape(pass)} psql -h 127.0.0.1 -p #{port} -U #{Shellwords.escape(user)} -d template1 -tA -c 'select 1' >/dev/null 2>&1; echo \"rc=$?\""
        test_local_command('wrong password is refused', bad, 'rc=2')
      end
    end

    # The port is the postgresql service's (read above). The superuser credential
    # is generated (weak), so it never matches the module's default
    # postgres/postgres — pass USERNAME/PASSWORD so MSF can authenticate.
    test_msf_exploit('exploit/multi/postgres/postgres_copy_from_program_cmd_exec',
                     rport: port,
                     options: { 'USERNAME' => user, 'PASSWORD' => pass, 'DATABASE' => 'template1' },
                     expect_privilege: 'user_rwx',
                     tier: 3)
  end
end

PostgresqlCopyRceTest.new.run
