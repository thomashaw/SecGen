contain laravel::install
contain laravel::config
contain laravel::apache
Class['laravel::install']
-> Class['laravel::config']
-> Class['laravel::apache']
