# Owns /etc/default/tftpd-hpa and the TFTP directory.
#
# address, allow_create, secure and extra_directories are shared: vulnerability
# modules append to them through <requires_with_params>, and the most permissive
# value present wins. With the defaults the server is loopback-only, chrooted
# (--secure) and refuses new uploads.
class tftpd_hpa::config {
  $secgen_parameters = secgen_functions::get_parameters($::base64_inputs_file)
  $directory         = $secgen_parameters['directory'][0]

  $addresses = $secgen_parameters['address'].filter |$a| { $a != '' }
  $addresses.each |$a| {
    # host:port, with the host optional (':69' means every interface)
    unless $a =~ /^[0-9.]*:[0-9]+$/ {
      fail("tftpd_hpa: address '${a}' must look like 127.0.0.1:69 or 0.0.0.0:69")
    }
  }
  if empty($addresses) {
    fail('tftpd_hpa: no address given')
  }
  # tftpd-hpa listens on one address: an exposed entry wins, else the first
  $exposed = $addresses.filter |$a| { $a =~ /^(0\.0\.0\.0)?:/ }
  $address = empty($exposed) ? { true => $addresses[0], default => $exposed[0] }

  $allow_create = !empty(pick($secgen_parameters['allow_create'], []).filter |$v| { downcase($v) == 'true' })
  $secure       = empty(pick($secgen_parameters['secure'], []).filter |$v| { downcase($v) == 'false' })

  $extra = unique(pick($secgen_parameters['extra_directories'], []).filter |$d| { $d != '' and $d != $directory })
  $extra.each |$d| {
    unless $d =~ /^\/[A-Za-z0-9_.\/-]*$/ {
      fail("tftpd_hpa: extra directory '${d}' must be an absolute path")
    }
  }
  # --secure takes exactly one directory, so the extra ones only apply without it
  $directories = $secure ? {
    true    => [$directory],
    default => [$directory] + $extra,
  }
  unless $directory =~ /^\/[A-Za-z0-9_.\/-]+$/ {
    fail("tftpd_hpa: directory '${directory}' must be an absolute path")
  }

  exec { 'create tftp directory':
    command => "/bin/mkdir -p ${directory}",
    creates => $directory,
    require => Class['tftpd_hpa::install'],
  }

  # in.tftpd aborts at start ("<dir> missing, aborting") if a listed directory
  # does not exist, and this service runs before the vulnerability module that
  # populates its extra directory. Create them here (root-owned, searchable);
  # the vulnerability module sets modes and contents later.
  $directories.each |$d| {
    if $d != $directory {
      exec { "create tftp extra directory ${d}":
        command => "/bin/mkdir -p ${d}",
        creates => $d,
        before  => File['/etc/default/tftpd-hpa'],
      }
    }
  }

  # owned by the tftp user so --create uploads can land; other modules add files here
  file { $directory:
    ensure  => directory,
    owner   => 'tftp',
    group   => 'tftp',
    mode    => '0755',
    require => Exec['create tftp directory'],
  }

  file { '/etc/default/tftpd-hpa':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => template('tftpd_hpa/tftpd-hpa.erb'),
    require => Class['tftpd_hpa::install'],
    notify  => Service['tftpd-hpa'],
  }
}
