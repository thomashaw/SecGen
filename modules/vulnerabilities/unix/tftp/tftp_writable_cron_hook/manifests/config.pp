# A subdirectory of the TFTP root that tftp can write to, a root cron job that runs a
# fixed script name from it, a note (at a stock TFTP wordlist name) hinting at the convention and a root-only flag.
#
# The tftpd_hpa service (a required module, applied first) exposes the server and turns
# uploads on through <requires_with_params>, and creates the served directory owned by
# tftp. This class only adds files below that directory and a cron.d file of its own.
class tftp_writable_cron_hook::config {
  $secgen_parameters = secgen_functions::get_parameters($::base64_inputs_file)
  $upload_subdir     = $secgen_parameters['upload_subdir'][0]
  $hook_name         = $secgen_parameters['hook_name'][0]
  $directory         = $secgen_parameters['directory'][0]
  $hint_filename     = $secgen_parameters['hint_filename'][0]
  $leaked_filenames  = $secgen_parameters['leaked_filenames']
  $strings_to_leak   = $secgen_parameters['strings_to_leak']

  # These end up in a cron line, so keep them to plain names
  unless $upload_subdir =~ /^[A-Za-z0-9_-]+$/ {
    fail("tftp_writable_cron_hook: upload_subdir '${upload_subdir}' must be a plain directory name")
  }
  unless $hook_name =~ /^[A-Za-z0-9_][A-Za-z0-9_.-]*$/ {
    fail("tftp_writable_cron_hook: hook_name '${hook_name}' must be a plain file name")
  }
  unless $directory =~ /^\/[A-Za-z0-9_.\/-]+$/ {
    fail("tftp_writable_cron_hook: directory '${directory}' must be an absolute path")
  }

  # A name from the TFTP wordlist (some contain ~), never a path
  unless $hint_filename =~ /^[A-Za-z0-9_.~-]+$/ and $hint_filename != $upload_subdir {
    fail("tftp_writable_cron_hook: hint_filename '${hint_filename}' must be a plain file name, not the upload subdirectory")
  }

  $hook_dir = "${directory}/${upload_subdir}"

  ensure_packages(['cron'])

  file { $hook_dir:
    ensure => directory,
    owner  => 'tftp',
    group  => 'tftp',
    mode   => '0755',
  }

  file { "${directory}/${hint_filename}":
    ensure  => file,
    owner   => 'tftp',
    group   => 'tftp',
    mode    => '0644',
    content => "Network team file drop\n\nFirmware images and update scripts are staged in ${upload_subdir}/.\nThe maintenance job checks that folder every minute. If it finds ${hook_name}\nit applies it and then deletes it.\n",
    require => File[$hook_dir],
  }

  # Puppet's cron type is not in core here, so use a cron.d file. The job runs as root,
  # from the upload directory, and removes the script once it has run.
  file { '/etc/cron.d/tftp-firmware-apply':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => "SHELL=/bin/sh\nPATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\n* * * * * root cd ${hook_dir} && [ -f ./${hook_name} ] && { /bin/sh ./${hook_name}; rm -f ./${hook_name}; } >/dev/null 2>&1\n",
    require => [Package['cron'], File[$hook_dir]],
  }

  # Root-only flag: the route to it is the root job.
  ::secgen_functions::leak_files { 'tftp_writable_cron_hook_flag':
    storage_directory => '/root',
    leaked_filenames  => $leaked_filenames,
    strings_to_leak   => $strings_to_leak,
    leaked_from       => 'tftp_writable_cron_hook',
    owner             => 'root',
    group             => 'root',
    mode              => '0600',
  }
}
