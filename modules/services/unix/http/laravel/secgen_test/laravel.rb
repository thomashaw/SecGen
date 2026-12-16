require_relative '../../../../../lib/post_provision_test'

# Tests the laravel service: a Laravel 12 app on Apache + php8.2-fpm backed by
# MySQL. A service, so it tops out at tier 2.
#
# Every read_fact is checked: port (service up, vhost answers), app_name (the
# welcome page title), db_name/db_username/db_password (.env holds them and
# that account can read the app's tables in that database), debug (APP_ENV and
# APP_DEBUG in .env) and owner (owns the project, PHP runs as it, and it can
# edit the app and run artisan).
class LaravelTest < PostProvisionTest
  APP_DIR = '/var/www/laravel'.freeze

  def initialize
    self.module_name = 'laravel'
    self.module_path = get_module_path(__FILE__)
    super
  end

  def input(key, default)
    v = self.json_inputs[key]&.first
    v.nil? || v.empty? ? default : v
  end

  # Blade's {{ }} escaping (PHP htmlspecialchars, ENT_QUOTES)
  def blade_escape(s)
    s.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;').gsub('"', '&quot;').gsub("'", '&#039;')
  end

  # Runs SQL as the app's database account (password via MYSQL_PWD, not argv).
  def app_sql(sql)
    run_command("MYSQL_PWD=#{Shellwords.escape(@db_password)} mysql -N -B " \
                "-u #{Shellwords.escape(@db_username)} #{Shellwords.escape(@db_name)} " \
                "-e #{Shellwords.escape(sql)} 2>&1")[:stdout].to_s.strip
  end

  def test_module
    super

    app_name     = input('app_name', 'Laravel')
    @db_name     = input('db_name', 'laravel')
    @db_username = input('db_username', 'laravel')
    @db_password = self.json_inputs['db_password']&.first.to_s
    debug        = input('debug', 'true') == 'true'
    owner        = input('owner', nil)
    php_user     = owner || 'www-data' # the account PHP-FPM serves the app as

    add_evidence('laravel .env (no secrets)', "grep -E '^(APP_NAME|APP_ENV|APP_DEBUG|DB_CONNECTION|DB_HOST|DB_DATABASE|DB_USERNAME)=' #{APP_DIR}/.env")
    add_evidence('laravel log tail', "tail -n 40 #{APP_DIR}/storage/logs/laravel.log 2>&1")
    add_evidence('apache error log tail', 'tail -n 40 /var/log/apache2/*error*.log 2>&1')

    tier(1) do
      test_local_command('laravel app installed', "test -f #{APP_DIR}/artisan && test -f #{APP_DIR}/public/index.php && echo present", 'present')
      test_local_command('php8.2-fpm installed', 'dpkg -l php8.2-fpm | grep -E "^ii"', 'php8.2-fpm')
      test_local_command('php8.2-mysql installed', 'dpkg -l php8.2-mysql | grep -E "^ii"', 'php8.2-mysql')
      test_local_command('mysql server installed', 'dpkg -l | grep -E "^ii +(mariadb|mysql)-server"', '-server')
      test_local_command('.env uses mysql', "grep -x 'DB_CONNECTION=\"mysql\"' #{APP_DIR}/.env", 'DB_CONNECTION')
      test_local_command('.env has the configured database',
                         "grep -xF #{Shellwords.escape("DB_DATABASE=\"#{@db_name}\"")} #{APP_DIR}/.env", 'DB_DATABASE')
      test_local_command('.env has the configured database user',
                         "grep -xF #{Shellwords.escape("DB_USERNAME=\"#{@db_username}\"")} #{APP_DIR}/.env", 'DB_USERNAME')
      app_env, app_debug = debug ? %w[local true] : %w[production false]
      test_local_command("APP_ENV=#{app_env} (debug=#{debug})", "grep -x 'APP_ENV=\"#{app_env}\"' #{APP_DIR}/.env", 'APP_ENV')
      test_local_command("APP_DEBUG=#{app_debug} (debug=#{debug})", "grep -x 'APP_DEBUG=\"#{app_debug}\"' #{APP_DIR}/.env", 'APP_DEBUG')
      if owner
        test_local_command("#{owner} owns the project", "stat -c %U #{APP_DIR}/app/Models/User.php", owner)
        test_local_command('laravel FPM pool runs as the owner', "grep -x 'user = #{owner}' /etc/php/8.2/fpm/pool.d/laravel.conf", owner)
      end
      test_local_command("storage writable by #{php_user}",
                         "runuser -u #{php_user} -- test -w #{APP_DIR}/storage/logs && echo writable", 'writable')
    end

    tier(2) do
      test_local_command('php8.2-fpm running', 'systemctl is-active php8.2-fpm', 'active')
      test_local_command("artisan runs as #{php_user} (Laravel 12)",
                         "cd #{APP_DIR} && php artisan --version", 'Laravel Framework 12.', user: php_user)
      test_service_up
      test_http('/', match: "<title>#{blade_escape(app_name)}</title>", label: 'welcome page shows app_name')
      if owner
        test_local_command("PHP workers run as #{owner}", "ps -o user= -C php-fpm8.2 | sort -u", owner)
        # the page requests above logged/cached through the app: those files are the owner's
        test_local_command("app writes storage/ as #{owner}",
                           "find #{APP_DIR}/storage/framework -type f ! -name .gitignore -newer #{APP_DIR}/artisan -printf '%u\\n' | sort -u", owner)
        # the developer can change the app and run artisan against the database
        test_command_succeeds("#{owner} can edit routes/web.php", "test -w #{APP_DIR}/routes/web.php", user: owner)
        test_local_command("#{owner} runs artisan against MySQL", "cd #{APP_DIR} && php artisan migrate:status 2>&1", 'create_users_table', user: owner)
      end
      # a missing route is answered by Laravel's router, not Apache's own 404
      test_http('/no-such-page-secgen', status: 404, match: 'Not Found', label: 'unknown route handled by Laravel (front controller)')

      if @db_password.empty?
        fail_check('database login as app user', 'no db_password in json_inputs', tier: 2)
      else
        migrations = app_sql('SELECT COUNT(*) FROM migrations')
        if migrations =~ /\A\d+\z/ && migrations.to_i > 0
          pass_check('migrations ran in the configured database', "#{@db_username}@#{@db_name}: #{migrations} migrations", tier: 2)
        else
          fail_check('migrations ran in the configured database', "#{@db_username}@#{@db_name}: #{migrations[0, 300].inspect}", tier: 2)
        end

        # SESSION_DRIVER=database: the page request above stores its session in MySQL
        sessions = app_sql('SELECT COUNT(*) FROM sessions')
        if sessions =~ /\A\d+\z/ && sessions.to_i > 0
          pass_check('app stores sessions in MySQL', "#{sessions} row(s) in #{@db_name}.sessions", tier: 2)
        else
          fail_check('app stores sessions in MySQL', "#{@db_name}.sessions: #{sessions[0, 300].inspect}", tier: 2)
        end
      end
    end
  end
end

LaravelTest.new.run
