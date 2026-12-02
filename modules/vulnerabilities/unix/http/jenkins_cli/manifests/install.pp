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

  # Jenkins 2.32.1 needs Java 8, which no supported Debian release packages
  # (the stretch archive isn't reachable from the provisioning network). Fetch
  # Temurin 8, as apache_druid_rce does, into a private directory so it doesn't
  # clash with any other module's JDK; the unit file runs it by path.
  $jdk_dir = '/opt/jenkins_cli-jdk8'
  ensure_packages(['wget', 'ca-certificates'])
  exec { 'jenkins_cli-download-jdk8':
    cwd     => '/tmp',
    command => 'wget -q -O /tmp/jenkins_cli-jdk8.tar.gz https://github.com/adoptium/temurin8-binaries/releases/download/jdk8u432-b06/OpenJDK8U-jdk_x64_linux_hotspot_8u432b06.tar.gz',
    creates => "${jdk_dir}/bin/java",
    timeout => 600,
    require => Package['wget', 'ca-certificates'],
  }
  -> exec { 'jenkins_cli-install-jdk8':
    command => "mkdir -p ${jdk_dir} && tar -xzf /tmp/jenkins_cli-jdk8.tar.gz -C ${jdk_dir} --strip-components=1 && rm -f /tmp/jenkins_cli-jdk8.tar.gz",
    creates => "${jdk_dir}/bin/java",
    timeout => 300,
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
    ensure  => running,
    enable  => true,
    require => Exec['jenkins_cli-install-jdk8'],
  }
}
