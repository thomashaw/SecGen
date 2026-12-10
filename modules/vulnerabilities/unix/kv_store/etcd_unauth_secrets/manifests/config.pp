# Seeds an application's configuration into etcd through the v2 API.
#
# Exposure (0.0.0.0) and the v2 switch come from the etcd service through
# <requires_with_params>; nothing here edits /etc/default/etcd or redeclares the
# service's classes. SecGen applies each module as its own puppet run with the
# service first, so etcd is already running; we wait for /health anyway.
# etcd's v2 and v3 stores are separate, so keys are written over v2.
class etcd_unauth_secrets::config {
  $secgen_parameters = secgen_functions::get_parameters($::base64_inputs_file)

  $port     = $secgen_parameters['port'][0]
  $app      = $secgen_parameters['app_name'][0]
  $username = $secgen_parameters['username'][0]
  $password = $secgen_parameters['password'][0]
  $strings  = $secgen_parameters['strings_to_leak']

  $base = "http://127.0.0.1:${port}/v2/keys/apps/${app}"

  exec { 'secgen_etcd_wait':
    command   => "/usr/bin/curl -fs -m 5 http://127.0.0.1:${port}/health | grep -q true",
    provider  => shell,
    tries     => 20,
    try_sleep => 3,
  }

  # key => value. The first string_to_leak is /flag, later ones /flag_2, /flag_3 ...
  $flag_pairs = $strings.reduce({}) |$memo, $s| {
    $n   = length($memo) + 1
    $key = $n ? { 1 => 'flag', default => "flag_${n}" }
    $memo + { $key => $s }
  }
  $pairs = { 'db/username' => $username, 'db/password' => $password } + $flag_pairs

  $pairs.each |$key, $value| {
    $q = shellquote($value)
    exec { "secgen_etcd_seed_${key}":
      command  => "/usr/bin/curl -fs -m 10 -X PUT ${base}/${key} --data-urlencode value=${q} >/dev/null",
      unless   => "/usr/bin/curl -fs -m 10 -G ${base}/${key} | /usr/bin/python3 -c 'import sys,json; sys.exit(0 if json.load(sys.stdin)[\"node\"][\"value\"] == sys.argv[1] else 1)' ${q}",
      provider => shell,
      require  => Exec['secgen_etcd_wait'],
    }
  }
}
