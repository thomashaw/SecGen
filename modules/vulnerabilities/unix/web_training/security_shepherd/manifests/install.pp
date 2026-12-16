# Installs Apache Tomcat 9 from the upstream binary tarball (Debian 12 ships
# only Tomcat 10, whose jakarta.* API Shepherd's javax.servlet app cannot use)
# on Debian's OpenJDK 17, MariaDB, and the Security Shepherd webapp.
#
# Layout follows the old Debian tomcat9 package so paths stay the same:
#   CATALINA_HOME /opt/tomcat9      binaries, root-owned, group tomcat
#   CATALINA_BASE /var/lib/tomcat9  conf, webapps, logs, work, temp
# and a systemd unit named tomcat9 runs it as the 'tomcat' user.
class security_shepherd::install {
  include stdlib

  $tomcat_version = '9.0.124'
  $tomcat_sha512  = '925e4fefe25b2ecccd032acd0b4cb1b506455037ed0f8b0e51824bed839c5e92bf5e58982b990d2fdcbc790bcda1a533db7faffb325f8a7baee939fc8ae871c1'
  $tomcat_file    = "apache-tomcat-${tomcat_version}.tar.gz"
  $tomcat_path    = "tomcat/tomcat-9/v${tomcat_version}/bin/${tomcat_file}"
  # dlcdn serves only current releases; archive.apache.org keeps every release
  # but is slower, so it is the fallback once this version is superseded.
  $tomcat_urls    = "https://dlcdn.apache.org/${tomcat_path} https://archive.apache.org/dist/${tomcat_path}"
  $tarball        = "/var/tmp/${tomcat_file}"
  $catalina_home  = '/opt/tomcat9'
  $catalina_base  = '/var/lib/tomcat9'
  $java_home      = "/usr/lib/jvm/java-17-openjdk-${facts['os']['architecture']}"

  Exec { path => ['/bin', '/usr/bin', '/usr/local/bin', '/sbin', '/usr/sbin'] }

  # openjdk's postinst fails if this directory is missing on some bases.
  file { '/etc/ssl/certs/java/':
    ensure => directory,
  }
  -> package { 'openjdk-17-jdk-headless':
    ensure => installed,
  }

  ensure_packages(['mariadb-server', 'curl', 'unzip'], {ensure => installed})

  group { 'tomcat':
    ensure => present,
    system => true,
  }
  -> user { 'tomcat':
    ensure => present,
    system => true,
    gid    => 'tomcat',
    home   => $catalina_base,
    shell  => '/usr/sbin/nologin',
  }

  # Download (trying each URL in turn), check the pinned SHA-512, unpack. A
  # tarball that fails the check is removed so a re-run fetches it again.
  $checksum = "echo '${tomcat_sha512}  ${tarball}' | sha512sum -c - >/dev/null 2>&1"
  exec { 'download and unpack tomcat9':
    command  => "if ! ${checksum}; then for u in ${tomcat_urls}; do curl -fsSL --retry 3 --retry-delay 10 --connect-timeout 60 -o ${tarball} \$u && ${checksum} && break; rm -f ${tarball}; done; fi; ${checksum} || { echo 'tomcat download failed or checksum mismatch' >&2; exit 1; }; mkdir -p ${catalina_home} && tar -xzf ${tarball} -C ${catalina_home} --strip-components=1 && rm -rf ${catalina_home}/webapps/* && chgrp -R tomcat ${catalina_home} && chmod -R g+rX ${catalina_home} && rm -f ${tarball}",
    creates  => "${catalina_home}/bin/catalina.sh",
    provider => shell,
    timeout  => 1800,
    require  => [Package['curl'], Group['tomcat']],
  }

  file { $catalina_base:
    ensure  => directory,
    owner   => 'root',
    group   => 'tomcat',
    mode    => '0755',
    require => Group['tomcat'],
  }
  -> file { "${catalina_base}/conf":
    ensure => directory,
    owner  => 'root',
    group  => 'tomcat',
    mode   => '0750',
  }
  -> exec { 'copy tomcat9 default conf':
    command => "cp -an ${catalina_home}/conf/. ${catalina_base}/conf/ && chgrp -R tomcat ${catalina_base}/conf && chmod -R g+rX ${catalina_base}/conf",
    creates => "${catalina_base}/conf/catalina.properties",
    require => Exec['download and unpack tomcat9'],
  }

  file { ["${catalina_base}/logs", "${catalina_base}/temp", "${catalina_base}/work", "${catalina_base}/webapps"]:
    ensure  => directory,
    owner   => 'tomcat',
    group   => 'tomcat',
    mode    => '0750',
    require => [User['tomcat'], File[$catalina_base]],
  }

  exec { 'remove-default-site':
    command => "rm -rf ${catalina_base}/webapps/*",
    require => File["${catalina_base}/webapps"],
  }

  -> file { "${catalina_base}/webapps/ROOT.zip":
    ensure => file,
    source => 'puppet:///modules/security_shepherd/ROOT.zip',
  }

  -> file { ["${catalina_base}/webapps/ROOT",
            "${catalina_base}/webapps/ROOT/WEB-INF",
            "${catalina_base}/webapps/ROOT/WEB-INF/classes"]:
    ensure => directory,
  }

  -> exec { 'extract ROOT':
    command => 'unzip -o ROOT.zip -d ROOT',
    cwd     => "${catalina_base}/webapps/",
    creates => "${catalina_base}/webapps/ROOT/admin/",
    require => Package['unzip'],
  }

  # Config files are root-owned and readable by the tomcat group only (the
  # keystore and database.properties hold passwords).
  Exec['copy tomcat9 default conf']
  -> file { "${catalina_base}/conf/shepherdKeystore.p12":
    ensure => file,
    owner  => 'root',
    group  => 'tomcat',
    mode   => '0640',
    source => 'puppet:///modules/security_shepherd/shepherdKeystore.p12',
  }
  -> file { "${catalina_base}/conf/server.xml":
    ensure  => file,
    owner   => 'root',
    group   => 'tomcat',
    mode    => '0640',
    source  => 'puppet:///modules/security_shepherd/server.xml',
    replace => true,
  }
  -> file { "${catalina_base}/conf/web.xml":
    ensure  => file,
    owner   => 'root',
    group   => 'tomcat',
    mode    => '0640',
    source  => 'puppet:///modules/security_shepherd/web.xml',
    replace => true,
  }
  -> file { "${catalina_base}/conf/database.properties":
    ensure => file,
    owner  => 'root',
    group  => 'tomcat',
    mode   => '0640',
    source => 'puppet:///modules/security_shepherd/database.properties',
  }
  # A drop-in, not a replacement for /etc/mysql/my.cnf: that file belongs to the
  # mysql module (which this module requires), and replacing it dropped the
  # module's settings, skip-ssl included. Its my.cnf includes conf.d last.
  -> file { '/etc/mysql/conf.d/security_shepherd.cnf':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    source  => 'puppet:///modules/security_shepherd/security_shepherd.cnf',
    require => Package['mariadb-server'],
  }

  # server.xml binds 80 and 443 while Tomcat runs as the unprivileged 'tomcat'
  # user, hence CAP_NET_BIND_SERVICE.
  file { '/etc/systemd/system/tomcat9.service':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => @("UNIT"),
      [Unit]
      Description=Apache Tomcat ${tomcat_version} (Security Shepherd)
      After=network.target mariadb.service

      [Service]
      Type=simple
      User=tomcat
      Group=tomcat
      Environment=JAVA_HOME=${java_home}
      Environment=CATALINA_HOME=${catalina_home}
      Environment=CATALINA_BASE=${catalina_base}
      Environment=CATALINA_TMPDIR=${catalina_base}/temp
      ExecStart=${catalina_home}/bin/catalina.sh run
      SuccessExitStatus=143
      AmbientCapabilities=CAP_NET_BIND_SERVICE
      Restart=on-failure
      RestartSec=10

      [Install]
      WantedBy=multi-user.target
      | UNIT
  }
  ~> exec { 'tomcat9-daemon-reload':
    command     => 'systemctl daemon-reload',
    refreshonly => true,
  }
  -> service { 'tomcat9':
    ensure    => running,
    name      => 'tomcat9',
    enable    => true,
    subscribe => [
      File["${catalina_base}/conf/server.xml"],
      File["${catalina_base}/conf/web.xml"],
      File["${catalina_base}/conf/database.properties"],
    ],
    require   => [
      Package['openjdk-17-jdk-headless'],
      Exec['extract ROOT'],
      File["${catalina_base}/logs", "${catalina_base}/temp", "${catalina_base}/work"],
    ],
  }
}
