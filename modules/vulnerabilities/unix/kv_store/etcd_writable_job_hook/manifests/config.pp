# Seed the ops keys through etcd's v2 API, install the root job and plant the flag.
#
# The required etcd service module exposes etcd on all interfaces and enables
# the v2 API through <requires_with_params>; this class never touches its files.
# Each SecGen module is its own puppet run and the service runs first.
class etcd_writable_job_hook::config {
  $secgen_parameters = secgen_functions::get_parameters($::base64_inputs_file)
  $key_prefix        = $secgen_parameters['key_prefix'][0]
  $port              = $secgen_parameters['port'][0]
  $leaked_filenames  = $secgen_parameters['leaked_filenames']
  $strings_to_leak   = $secgen_parameters['strings_to_leak']

  unless $key_prefix =~ /^\/[A-Za-z0-9_\/-]+[A-Za-z0-9_-]$/ {
    fail("etcd_writable_job_hook: key_prefix '${key_prefix}' must be an absolute key path such as /ops/backup")
  }
  unless $port =~ /^[0-9]+$/ {
    fail("etcd_writable_job_hook: port '${port}' is not a number")
  }

  $job_script = '/usr/local/sbin/ops-backup-job'
  $job_log    = '/var/log/ops-backup.log'
  $endpoint   = "http://127.0.0.1:${port}"

  # The default hook is harmless: it only records that it ran.
  $seed = {
    'schedule' => 'every minute',
    'target'   => '/srv/data',
    'pre_hook' => "echo 'pre-hook ok' >> ${job_log}",
  }

  exec { 'etcd-hook-wait':
    command   => "/usr/bin/curl -fs -m 5 ${endpoint}/health",
    tries     => 30,
    try_sleep => 2,
    require   => Class['etcd_writable_job_hook::install'],
  }

  # Written only when the key is missing, so a later run keeps what a student set.
  $seed.each |$name, $value| {
    exec { "etcd-hook-seed-${name}":
      command => ['/usr/bin/curl', '-fs', '-m', '10', '-X', 'PUT', "${endpoint}/v2/keys${key_prefix}/${name}",
                  '--data-urlencode', "value=${value}", '-o', '/dev/null'],
      unless  => "/usr/bin/curl -fs -m 5 -o /dev/null ${endpoint}/v2/keys${key_prefix}/${name}",
      require => Exec['etcd-hook-wait'],
      before  => Service['ops-backup-hook.timer'],
    }
  }

  file { $job_script:
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0755',
    content => template('etcd_writable_job_hook/ops-backup-job.erb'),
    require => Class['etcd_writable_job_hook::install'],
  }

  file { '/etc/systemd/system/ops-backup-hook.service':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => template('etcd_writable_job_hook/ops-backup-hook.service.erb'),
  }

  file { '/etc/systemd/system/ops-backup-hook.timer':
    ensure  => file,
    owner   => 'root',
    group   => 'root',
    mode    => '0644',
    content => template('etcd_writable_job_hook/ops-backup-hook.timer.erb'),
  }

  exec { 'ops-backup-hook-daemon-reload':
    command     => '/bin/systemctl daemon-reload',
    refreshonly => true,
    subscribe   => [File['/etc/systemd/system/ops-backup-hook.service'], File['/etc/systemd/system/ops-backup-hook.timer']],
  }

  service { 'ops-backup-hook.timer':
    ensure  => running,
    enable  => true,
    require => [Exec['ops-backup-hook-daemon-reload'], File[$job_script]],
  }

  # Root-only flag, outside any directory the job or etcd serves.
  ::secgen_functions::leak_files { 'etcd_writable_job_hook_flag':
    storage_directory => '/root',
    leaked_filenames  => $leaked_filenames,
    strings_to_leak   => $strings_to_leak,
    leaked_from       => 'etcd_writable_job_hook',
    owner             => 'root',
    group             => 'root',
    mode              => '0600',
  }
}
