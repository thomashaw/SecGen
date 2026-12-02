# Class: jenkins_cli
# Install process for Jenkins cli
# https://github.com/rapid7/metasploit-framework/blob/master/documentation/modules/exploit/linux/http/jenkins_cli_deserialization.md
class jenkins_cli::install {
  Exec { path => [ '/bin/', '/sbin/' , '/usr/bin/', '/usr/sbin/' ] }

  $secgen_parameters = secgen_functions::get_parameters($::base64_inputs_file)
  $user = $secgen_parameters['unix_username'][0]
  $port = $secgen_parameters['port'][0]

  $modulename = 'jenkins_cli'
  $releasename = 'jenkins.war'
  $splits = ["${releasename}.partaa",
  "${releasename}.partab"]

  $splits.each |String $split| {
    file { "/tmp/${split}":
      ensure => file,
      source => "puppet:///modules/${modulename}/${split}",
    }
  }

  # This old Jenkins needs Java 8, which only Debian stretch packages. Stretch is
  # on archive.debian.org; on KVM guests that is reached through the local
  # package mirror (the provisioning network has no direct route out). Its keys
  # may be in the removed-keys keyring on newer bases, so trust both keyrings,
  # and its Release file is long past any Valid-Until.
  $stretch_url = secgen_functions::mirror_url('http://archive.debian.org/debian/')
  $stretch_keys = '/usr/share/keyrings/debian-archive-keyring.gpg,/usr/share/keyrings/debian-archive-removed-keys.gpg'
  file { '/etc/apt/sources.list.d/stretch.list':
    ensure  => file,
    content => "deb [check-valid-until=no signed-by=${stretch_keys}] ${stretch_url} stretch main\n",
  }
  -> exec { 'update-packages':
    command => 'apt update'
  }
  -> package { 'install-jdk8':
    ensure => installed,
    name   => 'openjdk-8-jdk',
  }

  exec { 'rebuild-archive':
    cwd     => '/tmp/',
    command => "cat ${releasename}.parta* >/usr/local/bin/${releasename}",
  }
  -> file { '/etc/systemd/system/jenkins.service':
    content => template("${modulename}/jenkins.service.erb"),
    owner   => 'root',
    mode    => '0755',
  }
  -> service { 'jenkins':
    ensure => running,
    enable => true,
  }
}
