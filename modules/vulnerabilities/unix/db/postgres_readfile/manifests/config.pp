# Configure the PostgreSQL arbitrary-file-read misconfiguration.
#
# The required postgresql service module does the rest through
# <requires_with_params>: it creates the login role with this module's username,
# password and auth_method, gives it its own database (COPY stages the read in a
# temporary table there), binds every interface and writes the role's network
# pg_hba rules. The one dangerous thing this class adds is the grant, plus the
# file to read.
#
# Each SecGen module is applied as its own puppet run and the service runs
# first, so the cluster is up by the time this class is applied.
class postgres_readfile::config {
  $secgen_parameters = secgen_functions::get_parameters($::base64_inputs_file)
  $username          = $secgen_parameters['username'][0]
  $port              = $secgen_parameters['port'][0]
  $storage_directory = $secgen_parameters['storage_directory'][0]
  $leaked_filenames  = $secgen_parameters['leaked_filenames']
  $strings_to_leak   = $secgen_parameters['strings_to_leak']

  unless $username =~ /^[A-Za-z0-9_.-]+$/ {
    fail("postgres_readfile: username '${username}' is not a plain role name")
  }

  unless $port =~ /^[0-9]+$/ {
    fail("postgres_readfile: port '${port}' is not a number")
  }

  exec { 'secgen-readfile-wait':
    command   => "/usr/bin/pg_isready -q -p ${port}",
    tries     => 15,
    try_sleep => 2,
  }

  # Membership of pg_read_server_files lets COPY ... FROM read any file the
  # database process can reach.
  exec { 'secgen-readfile-grant':
    command  => "/usr/sbin/runuser -u postgres -- /usr/bin/psql -p ${port} -v ON_ERROR_STOP=1 -q -c 'GRANT pg_read_server_files TO \"${username}\"'",
    unless   => "/usr/sbin/runuser -u postgres -- /usr/bin/psql -p ${port} -tAc \"SELECT pg_has_role('${username}','pg_read_server_files','MEMBER')\" | grep -qx t",
    provider => shell,
    require  => Exec['secgen-readfile-wait'],
  }

  # Plant the flag at a server-readable path. mode 0644 lets the database
  # process (the postgres user) read it; leak_files creates the directory.
  ::secgen_functions::leak_files { 'postgres_readfile_flag':
    storage_directory => $storage_directory,
    leaked_filenames  => $leaked_filenames,
    strings_to_leak   => $strings_to_leak,
    leaked_from       => 'postgres_readfile',
    owner             => 'root',
    group             => 'root',
    mode              => '0644',
  }
}
