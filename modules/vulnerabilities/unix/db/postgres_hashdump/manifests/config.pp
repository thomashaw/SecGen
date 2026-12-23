# Adds a weakly-protected superuser that can log in over the network, so the
# password hashes in pg_shadow/pg_authid can be dumped over the wire.
#
# Design notes:
#  - The role is created with an md5-encrypted password (SET password_encryption =
#    'md5' for the session) and the service's remote rule uses md5. md5 is
#    universally supported by the Metasploit postgres client and gives a trivially
#    crackable hash, which is the point of the lesson.
#  - Exposure comes from the required postgresql service through
#    <requires_with_params>: this module appends '*' to its listen_addresses and
#    its username to remote_users, so the service renders the listener and the
#    'host all <username> 0.0.0.0/0 md5' rule ahead of its loopback lines.
#  - SecGen applies each module as its own puppet run, with the service first, so
#    the cluster is up when this runs. This catalog must not reference the
#    service's classes.
class postgres_hashdump::config {
  $secgen_parameters = secgen_functions::get_parameters($::base64_inputs_file)

  $username  = $secgen_parameters['username'][0]
  $port      = $secgen_parameters['port'][0]
  $password  = $secgen_parameters['password'][0]
  $setup_sql = '/var/lib/postgresql/secgen_hashdump_setup.sql'

  unless $port =~ /^[0-9]+$/ {
    fail("postgres_hashdump: port '${port}' is not a number")
  }

  exec { 'secgen_pg_hashdump_wait':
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
    content   => template('postgres_hashdump/superuser.sql.erb'),
    show_diff => false,
    require   => Exec['secgen_pg_hashdump_wait'],
  }

  exec { 'secgen_pg_create_superuser':
    command  => "/usr/sbin/runuser -u postgres -- /usr/bin/psql -p ${port} -v ON_ERROR_STOP=1 -q -f ${setup_sql}; rc=\$?; rm -f ${setup_sql}; exit \$rc",
    provider => shell,
    require  => File[$setup_sql],
  }
}
