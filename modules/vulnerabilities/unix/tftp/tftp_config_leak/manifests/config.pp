# Writes a Cisco-IOS-style running config into the TFTP root served by the
# tftpd_hpa service. The service is required through <requires_with_params>
# (it appends 0.0.0.0:69 to its address) and runs first, as its own puppet run,
# so the directory exists. This catalog must not reference the service's
# classes or edit /etc/default/tftpd-hpa. The file is world-readable (0644),
# which tftpd-hpa needs to serve it.
class tftp_config_leak::config {
  $secgen_parameters = secgen_functions::get_parameters($::base64_inputs_file)

  $username        = $secgen_parameters['username'][0]
  $password        = $secgen_parameters['password'][0]
  $config_filename = $secgen_parameters['config_filename'][0]
  $directory       = $secgen_parameters['directory'][0]
  $strings_to_leak = $secgen_parameters['strings_to_leak']

  unless $config_filename =~ /^[A-Za-z0-9_.-]+$/ {
    fail("tftp_config_leak: config_filename '${config_filename}' must be a plain file name")
  }

  file { "${directory}/${config_filename}":
    ensure    => file,
    owner     => 'tftp',
    group     => 'tftp',
    mode      => '0644',
    content   => template('tftp_config_leak/running-config.erb'),
    show_diff => false,
  }
}
