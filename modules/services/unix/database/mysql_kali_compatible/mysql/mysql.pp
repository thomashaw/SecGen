ensure_packages('mariadb-server')

user { 'mysql':
  ensure => 'present',
  gid    => 'mysql',
} ->
group { 'mysql':
  ensure => 'present',
} ->
file { '/var/log/mysql':
  ensure => 'directory',
  owner  => 'mysql',
  group  => 'mysql',
  mode   => '0755',
} ->

# my.cnf (from this Puppet module) puts the socket and pid file in /run/mysqld,
# but MariaDB 11.8 on Kali uses /run/mariadbd and nothing creates /run/mysqld,
# so mariadbd fails with "Bind on unix socket: No such file or directory".
# A tmpfiles.d entry creates it now and again at every boot.
file { '/etc/tmpfiles.d/mysqld.conf':
  ensure  => file,
  content => "d /run/mysqld 0755 mysql mysql -\n",
} ->
exec { 'create /run/mysqld':
  command => '/usr/bin/systemd-tmpfiles --create /etc/tmpfiles.d/mysqld.conf',
  creates => '/run/mysqld',
} ->

class { '::mysql::server':
  package_name     => 'mariadb-server',
  service_name     => 'mariadb',
  package_manage   => false,
  service_manage   => true,
  override_options => {
    'mysqld' => {
      'ssl' => false,
      'skip-ssl' => true,
      'require_secure_transport' => false,
    },
    'client' => {
      'ssl' => false,
    }
  }
  
} ->

exec { 'start_and_enable_mariadb':
  command     => '/usr/bin/systemctl start mariadb && /usr/bin/systemctl enable mariadb',
  logoutput   => true,
}
