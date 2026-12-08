# Plant the two files the attack follows: a note in the TFTP directory, at a
# name from the stock TFTP wordlist, that
# names an absolute path, and a world-readable configuration file at that path
# under the application directory.
#
# The tftpd_hpa service runs first and owns /etc/default/tftpd-hpa and the TFTP
# directory; this class writes files of its own and never edits the defaults file.
class tftp_no_chroot_file_read::config {
  $secgen_parameters = secgen_functions::get_parameters($::base64_inputs_file)
  $app_directory     = $secgen_parameters['app_directory'][0]
  $username          = $secgen_parameters['username'][0]
  $password          = $secgen_parameters['password'][0]
  $strings_to_leak   = $secgen_parameters['strings_to_leak']
  $directory         = $secgen_parameters['directory'][0]
  $hint_filename     = $secgen_parameters['hint_filename'][0]

  # A name from the TFTP wordlist (some contain ~), never a path
  unless $hint_filename =~ /^[A-Za-z0-9_.~-]+$/ {
    fail("tftp_no_chroot_file_read: hint_filename '${hint_filename}' must be a plain file name")
  }

  unless $app_directory =~ /^\/[A-Za-z0-9_.\/-]*[A-Za-z0-9_.-]$/ {
    fail("tftp_no_chroot_file_read: app_directory '${app_directory}' must be an absolute path")
  }
  unless $directory =~ /^\/[A-Za-z0-9_.\/-]+$/ {
    fail("tftp_no_chroot_file_read: directory '${directory}' must be an absolute path")
  }

  $config_dir  = "${app_directory}/etc"
  $config_file = "${config_dir}/backup.conf"

  exec { 'tftp_no_chroot_file_read: create config directory':
    command => "/bin/mkdir -p ${config_dir}",
    creates => $config_dir,
  }

  # tftpd-hpa runs as the tftp user, so the path must be searchable (o+x) and
  # the file readable (o+r) by others.
  file { $app_directory:
    ensure  => directory,
    owner   => 'root',
    group   => 'root',
    mode    => '0755',
    require => Exec['tftp_no_chroot_file_read: create config directory'],
  }

  file { $config_dir:
    ensure  => directory,
    owner   => 'root',
    group   => 'root',
    mode    => '0755',
    require => Exec['tftp_no_chroot_file_read: create config directory'],
  }

  $notes = join($strings_to_leak.map |$s| { "# ${s}\n" }, '')

  file { $config_file:
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => "# NetBackup agent configuration\n${notes}[agent]\nschedule = nightly\nusername = ${username}\npassword = ${password}\n",
    require => File[$config_dir],
  }

  # The hint: a file in the TFTP directory that gives away an absolute path
  file { "${directory}/${hint_filename}":
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => "Backup agent notes\n\nThe backup agent reads its settings from ${config_file}\nPlease keep this server restricted to the staff network.\n",
  }
}
