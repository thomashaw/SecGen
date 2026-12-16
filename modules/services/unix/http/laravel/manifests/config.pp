# == Class: laravel::config
#
# Creates the app's MySQL database and user, writes the app name, environment
# and database settings into .env, runs the migrations, and sets ownership: the
# optional owner account gets the project tree, www-data the writable paths.
class laravel::config {
  $secgen_parameters = secgen_functions::get_parameters($::base64_inputs_file)
  $app_name    = $secgen_parameters['app_name'][0]
  $db_name     = $secgen_parameters['db_name'][0]
  $db_username = $secgen_parameters['db_username'][0]
  $db_password = $secgen_parameters['db_password'][0]
  $debug       = str2bool($secgen_parameters['debug'][0])
  $owner_raw   = $secgen_parameters['owner']
  $owner       = ($owner_raw != undef and $owner_raw[0] != undef and $owner_raw[0] != '') ? {
    true    => $owner_raw[0],
    default => undef,
  }
  $app_env   = $debug ? { true => 'local', default => 'production' }
  $app_debug = $debug ? { true => 'true', default => 'false' }

  $app_dir = '/var/www/laravel'
  $env_file = "${app_dir}/.env"

  Exec { path => ['/bin', '/usr/bin', '/usr/local/bin', '/sbin', '/usr/sbin'] }

  mysql::db { $db_name:
    user     => $db_username,
    password => $db_password,
    host     => 'localhost',
    grant    => ['ALL'],
  }

  # .env values are written double-quoted (app_name may contain spaces), with
  # backslash, double quote and dollar escaped for phpdotenv.
  $env_settings = {
    'APP_NAME'       => $app_name,
    'APP_ENV'        => $app_env,
    'APP_DEBUG'      => $app_debug,
    'DB_CONNECTION'  => 'mysql',
    'DB_HOST'        => 'localhost',
    'DB_PORT'        => '3306',
    'DB_DATABASE'    => $db_name,
    'DB_USERNAME'    => $db_username,
    'DB_PASSWORD'    => $db_password,
  }
  $env_settings.each |$key, $value| {
    $escaped = regsubst($value, '([\\\\"$])', '\\\\\1', 'G')
    file_line { "laravel .env ${key}":
      path   => $env_file,
      line   => "${key}=\"${escaped}\"",
      match  => "^#?\\s*${key}=",
      before => Exec['laravel: migrate'],
    }
  }

  # The skeleton's SQLite file is unused once the app is on MySQL.
  file { "${app_dir}/database/database.sqlite":
    ensure => absent,
  }

  exec { 'laravel: migrate':
    command   => 'php artisan migrate --force --no-interaction',
    cwd       => $app_dir,
    logoutput => true,
    timeout   => 600,
    require   => Mysql::Db[$db_name],
  }

  if $owner {
    # The owner edits the project; www-data (its group) can still write storage/
    # and bootstrap/cache/, and new files there keep the group (setgid dirs).
    exec { 'laravel: owner joins www-data':
      command => "usermod -a -G www-data ${owner}",
      unless  => "id -nG ${owner} | grep -qw www-data",
    }
    -> exec { 'laravel: owner owns the project':
      command => "chown -R ${owner}:www-data ${app_dir} && chmod -R g+rwX ${app_dir}/storage ${app_dir}/bootstrap/cache && find ${app_dir}/storage ${app_dir}/bootstrap/cache -type d -exec chmod g+s {} +",
      require => Exec['laravel: migrate'],
    }
  } else {
    exec { 'laravel: www-data owns storage and cache':
      command => "chown -R www-data:www-data ${app_dir}/storage ${app_dir}/bootstrap/cache",
      require => Exec['laravel: migrate'],
    }
  }
}
