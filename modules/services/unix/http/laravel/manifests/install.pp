# == Class: laravel::install
#
# Installs PHP 8.2 (FPM and the extensions Laravel needs) and Composer from
# Debian, then creates a Laravel 12 project in /var/www/laravel with Composer.
class laravel::install {
  $app_dir = '/var/www/laravel'

  Exec {
    path        => ['/bin', '/usr/bin', '/usr/local/bin', '/sbin', '/usr/sbin'],
    environment => ['HOME=/root', 'COMPOSER_HOME=/root/.composer', 'COMPOSER_ALLOW_SUPERUSER=1'],
  }

  $php_packages = [
    'php8.2-fpm', 'php8.2-cli', 'php8.2-mysql', 'php8.2-xml', 'php8.2-mbstring',
    'php8.2-curl', 'php8.2-zip', 'php8.2-bcmath', 'php8.2-intl', 'php8.2-sqlite3',
  ]
  ensure_packages($php_packages)
  ensure_packages(['composer', 'unzip', 'git'])

  file { '/var/www':
    ensure => directory,
    mode   => '0755',
  }

  # Laravel 13 needs PHP 8.3; ^12.0 keeps to releases that run on PHP 8.2.
  # The skeleton's post-create scripts copy .env.example to .env and generate
  # APP_KEY; config.pp then points .env at MySQL.
  exec { 'laravel: composer create-project':
    command   => "composer create-project --no-interaction --prefer-dist laravel/laravel:^12.0 ${app_dir}",
    creates   => "${app_dir}/artisan",
    timeout   => 1800,
    logoutput => true,
    require   => [Package[$php_packages], Package['composer'], Package['unzip'], Package['git'], File['/var/www']],
  }
}
