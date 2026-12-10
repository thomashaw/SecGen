# Writes /etc/default/etcd with the client URL and a matching advertise URL.
#
# listen_address and enable_v2 are shared: vulnerability modules append to
# them through <requires_with_params>, and the most permissive value wins.
class etcd::config {
  $secgen_parameters = secgen_functions::get_parameters($::base64_inputs_file)
  $port              = $secgen_parameters['port'][0]

  $listens = $secgen_parameters['listen_address'].filter |$a| { $a != '' }
  $listens.each |$a| {
    unless $a =~ /^[0-9]{1,3}(\.[0-9]{1,3}){3}$/ {
      fail("etcd: listen_address '${a}' must be an IPv4 address such as 127.0.0.1 or 0.0.0.0")
    }
  }
  if empty($listens) {
    fail('etcd: no listen_address given')
  }
  $listen_address = ('0.0.0.0' in $listens) ? { true => '0.0.0.0', default => $listens[0] }

  $enable_v2 = !empty(pick($secgen_parameters['enable_v2'], []).filter |$v| { downcase($v) == 'true' })

  # etcd rejects a wildcard advertise URL, so fall back to loopback
  if $listen_address == '0.0.0.0' {
    $advertise_address = '127.0.0.1'
  } else {
    $advertise_address = $listen_address
  }

  file { '/etc/default/etcd':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => template('etcd/etcd.erb'),
    require => Class['etcd::install'],
    notify  => Service['etcd'],
  }
}
