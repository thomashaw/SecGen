# Adds a superuser with a weak password that can log in over the network, so
# COPY ... FROM PROGRAM can be driven over the wire to run OS commands as the
# postgres account.
#
# Exposure comes from the required postgresql service through
# <requires_with_params>: this module appends '*' to its listen_addresses and
# its username to remote_users, so the service renders the listener and the
# network pg_hba rule. This class only creates or updates the role.
class postgresql_copy_rce::config {
  $secgen_parameters = secgen_functions::get_parameters($::base64_inputs_file)
  $username  = $secgen_parameters['username'][0]
  $port      = $secgen_parameters['port'][0]
  $password  = $secgen_parameters['password'][0]
  $setup_sql = '/var/lib/postgresql/secgen_copy_rce_setup.sql'

  unless $port =~ /^[0-9]+$/ {
    fail("postgresql_copy_rce: port '${port}' is not a number")
  }

  exec { 'secgen_copy_rce_wait':
    command   => "/usr/bin/pg_isready -q -p ${port}",
    tries     => 15,
    try_sleep => 2,
  }

  # The SQL holds the password, so it is removed as soon as psql has run it.
  file { $setup_sql:
    ensure    => file,
    owner     => 'postgres',
    group     => 'postgres',
    mode      => '0600',
    content   => template('postgresql_copy_rce/setup.sql.erb'),
    show_diff => false,
    require   => Exec['secgen_copy_rce_wait'],
  }

  exec { 'secgen_copy_rce_role':
    command  => "/usr/sbin/runuser -u postgres -- /usr/bin/psql -p ${port} -v ON_ERROR_STOP=1 -q -f ${setup_sql}; rc=\$?; rm -f ${setup_sql}; exit \$rc",
    provider => shell,
    require  => File[$setup_sql],
  }
}
