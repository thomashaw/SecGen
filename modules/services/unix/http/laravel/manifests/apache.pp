# == Class: laravel::apache
#
# Apache vhost for the app's public/ directory; PHP goes to php8.2-fpm over its
# Unix socket, and mod_rewrite serves Laravel's front-controller .htaccess.
class laravel::apache {
  $secgen_parameters = secgen_functions::get_parameters($::base64_inputs_file)
  $port = $secgen_parameters['port'][0]

  $docroot = '/var/www/laravel/public'

  service { 'php8.2-fpm':
    ensure => running,
    enable => true,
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
    custom_fragment => "<FilesMatch \\.php$>\n  SetHandler \"proxy:unix:/run/php/php8.2-fpm.sock|fcgi://localhost\"\n</FilesMatch>",
    require         => Service['php8.2-fpm'],
  }

  file { '/etc/apache2/sites-enabled/000-default.conf':
    ensure => absent,
    notify => Class['apache::service'],
  }
}
