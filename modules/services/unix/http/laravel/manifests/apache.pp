# == Class: laravel::apache
#
# Apache vhost for the app's public/ directory; PHP goes to php8.2-fpm over a
# Unix socket (a pool running as the owner, if there is one, else the stock www
# pool), and mod_rewrite serves Laravel's front-controller .htaccess.
class laravel::apache {
  $secgen_parameters = secgen_functions::get_parameters($::base64_inputs_file)
  $port = $secgen_parameters['port'][0]
  $owner_raw = $secgen_parameters['owner']
  $owner     = ($owner_raw != undef and $owner_raw[0] != undef and $owner_raw[0] != '') ? {
    true    => $owner_raw[0],
    default => undef,
  }

  $docroot = '/var/www/laravel/public'

  service { 'php8.2-fpm':
    ensure => running,
    enable => true,
  }

  if $owner {
    $fpm_socket = '/run/php/php8.2-fpm-laravel.sock'
    file { '/etc/php/8.2/fpm/pool.d/laravel.conf':
      ensure  => file,
      content => "[laravel]\nuser = ${owner}\ngroup = ${owner}\nlisten = ${fpm_socket}\nlisten.owner = www-data\nlisten.group = www-data\nlisten.mode = 0660\npm = dynamic\npm.max_children = 5\npm.start_servers = 1\npm.min_spare_servers = 1\npm.max_spare_servers = 2\n",
      notify  => Service['php8.2-fpm'],
    }
  } else {
    $fpm_socket = '/run/php/php8.2-fpm.sock'
  }

  class { '::apache':
    mpm_module    => 'prefork',
    default_vhost => false,
  }
  include ::apache::mod::rewrite
  include ::apache::mod::proxy
  include ::apache::mod::proxy_fcgi

  ::apache::vhost { 'laravel':
    priority        => '05', # ahead of the apache module's own vhost on the same port
    port            => $port,
    docroot         => $docroot,
    manage_docroot  => false,
    options         => ['FollowSymLinks'],
    override        => ['All'],
    custom_fragment => "<FilesMatch \\.php$>\n  SetHandler \"proxy:unix:${fpm_socket}|fcgi://localhost\"\n</FilesMatch>",
    require         => Service['php8.2-fpm'],
  }

  file { '/etc/apache2/sites-enabled/000-default.conf':
    ensure => absent,
    notify => Class['apache::service'],
  }
}
