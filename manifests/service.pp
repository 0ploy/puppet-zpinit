# @summary Manage a zpinit service: write its `services/*.toml` and drive its runtime state.
#
# This define is the counterpart of `supervisord::program`. It writes the
# TOML definition under `$zpinit::services_dir` AND declares a matching
# `service { <name>: provider => zpinit }` resource, so a single declaration
# both defines and supervises the process.
#
# Migration from supervisord: the supervisord-era parameters
# (`command`, `autorestart`, `numprocs`, `priority`,
# `stopsignal`, `stopwaitsecs`, `user`, `directory`, `environment`,
# `redirect_stderr`, `stdout_logfile`/`stderr_logfile`) are accepted under
# their original names and mapped onto zpinit's schema, so a hiera
# `supervisord::programs` hash usually migrates by renaming the top-level key
# to `zpinit::services`. Parameters with no zpinit equivalent
# (`ensure_process`, `startsecs`, `startretries`, `exitcodes`, `numprocs_start`, `process_name`,
# `stopasgroup`, `killasgroup`, `umask`, `serverurl`, the log
# capture/events knobs) are accepted-and-ignored so existing data
# does not have to be stripped first; they are listed at the bottom.
#
# zpinit-native parameters (`restart`, the `backoff_*` family, `replicas`/
# `replicas_min`/`replicas_max`, `reload_signal`/`reload_command`/
# `reload_on_change`, `reloadable`, `group`, `cwd`, `ready`, `log`,
# `on_boot_failure`) are also exposed for definitions written natively. The
# `extra_config` escape hatch merges arbitrary keys/tables into the TOML for
# anything not modelled here.
#
# @param command
#   The argv to run. Native zpinit form is an Array[String] (no shell). A
#   String is shell-word-split for supervisord compatibility; if it relies on
#   shell features (pipes, `&&`, redirects, `$VAR`, globs) wrap it yourself as
#   `['sh', '-c', '...']` -- zpinit execs argv directly with no shell.
# @param ensure
#   `present` (default) writes the TOML; `absent` removes it (and, when
#   `manage_service` is set, stops the service first).
# @param manage_service
#   When `false` (default) this define ONLY manages the `services/*.toml` file
#   and declares NO `service` resource -- the running state is owned elsewhere
#   (an upstream module's `Service[X]` flipped to `provider => zpinit`, the
#   site-level `services` hash, or zpinit autostart). When `true` it ALSO
#   declares `service { <name>: provider => zpinit }` and wires the file to it,
#   so a single declaration both defines and supervises the process -- use this
#   for standalone zpinit-native services that have no upstream service.
# @param service_ensure
#   Service runtime state when `manage_service` is `true`: `running` (default)
#   or `stopped`. Ignored when `manage_service` is `false`.
# @param service_name
#   zpinit service name (the `name =` TOML key and the service resource
#   title). Defaults to the resource title. Must match `^[a-zA-Z0-9_-]+$`.
# @param priority
#   Lower starts earlier. Rendered as a zero-padded numeric filename prefix
#   (`0050_<name>.toml`); zpinit starts services in filename order and strips
#   the prefix to derive the name.
# @param autorestart
#   supervisord restart policy. `true` -> `always`, `false` -> `never`,
#   `'unexpected'` -> `on-failure`. Ignored if `restart` is set directly.
# @param restart
#   zpinit-native restart policy; wins over `autorestart` when both are given.
# @param autostart
#   `false` parks the service disabled (`enable => false`); default enabled.
# @param numprocs
#   supervisord process count -> zpinit `replicas`. Ignored if `replicas` set.
# @param replicas
#   zpinit replica count: a positive Integer or the string `'auto'`.
# @param stopsignal
#   Graceful-stop signal; `SIG` prefix optional (`TERM` or `SIGTERM`).
# @param stopwaitsecs
#   Seconds before SIGKILL escalation -> zpinit `stop_timeout = "<n>s"`.
# @param directory
#   Working directory (supervisord name). `cwd` is the native alias.
# @param environment
#   Per-service env hash -> `[env]`. Values are stringified (zpinit env is
#   string->string). `program_environment` is accepted as an alias.
# @param redirect_stderr
#   When true, stderr is sent to the same destination as stdout.
# @param stdout_logfile
# @param stderr_logfile
#   Log destinations -> `[log]`. supervisord's `AUTO`/`NONE`/`syslog` sentinels
#   map to zpinit's `inherit` (container stdout/stderr); any other value is
#   a path, a relative one resolved against `zpinit::supervisord_log_path`.
#   `{index}` in a path expands per replica. Unset, the stream uses the
#   default from `zpinit::log` (a file under its `dir`, else `inherit`).
# @param stdout_logfile_maxbytes
# @param stderr_logfile_maxbytes
# @param stdout_logfile_backups
# @param stderr_logfile_backups
#   Rotation limits -> `[log].max_size` / `[log].backups` (zpinit >= 0.10.0).
#   zpinit keeps one limit per service; stdout's value wins.
# @param ready
#   zpinit `[ready]` probe, e.g.
#   `{ 'command' => ['redis-cli','ping'], 'interval' => '500ms', 'timeout' => '30s' }`.
# @param on_boot_failure
#   What this service failing its start at container boot does to the
#   container: `continue` logs the failure and boots the remaining services,
#   `fail` stops them and ends zpinit, which ends the container. Unset (the
#   default) it takes `zpinit::on_boot_failure`, which is `continue`. Only
#   the container's boot consults it; a service that fails later, or one
#   started by a reload, never ends the container.
# @param extra_config
#   Arbitrary extra TOML keys/tables merged last (escape hatch for keys not
#   modelled by a named parameter). A key set here wins over the value a
#   named parameter rendered.
define zpinit::service (
  Variant[String[1], Array[String[1], 1]]              $command,
  Enum['present', 'absent']                            $ensure          = 'present',
  Boolean                                              $manage_service  = false,
  Enum['running', 'stopped']                           $service_ensure  = 'running',

  String[1]                                            $service_name    = $title,
  Integer[0, 9999]                                     $priority        = 50,

  # --- supervisord-compatible knobs (mapped onto zpinit) ---
  # autostart/autorestart accept loose forms (Boolean or quoted string) because
  # supervisord::program was untyped and hiera data carries both `true` and
  # `'true'`; they are coerced below. autorestart also accepts 'unexpected'.
  Optional[Variant[Boolean, String[1]]]                $autorestart     = undef,
  Optional[Variant[Boolean, String[1]]]                $autostart       = undef,
  Optional[Integer[1]]                                 $numprocs        = undef,
  Optional[String[1]]                                  $stopsignal      = undef,
  Optional[Integer[0]]                                 $stopwaitsecs    = undef,
  Optional[String[1]]                                  $user            = undef,
  Optional[Stdlib::Absolutepath]                       $directory       = undef,
  Optional[Hash[String[1], NotUndef]]                  $environment     = undef,
  Optional[Hash[String[1], NotUndef]]                  $program_environment = undef,
  Optional[String[1]]                                  $env_var         = undef,
  Optional[Boolean]                                    $redirect_stderr = undef,
  Optional[String[1]]                                  $stdout_logfile  = undef,
  Optional[String[1]]                                  $stderr_logfile  = undef,

  # --- zpinit-native knobs ---
  Optional[String[1]]                                  $group           = undef,
  Optional[Stdlib::Absolutepath]                       $cwd             = undef,
  Optional[Enum['always', 'on-failure', 'never']]      $restart         = undef,
  Optional[String[1]]                                  $backoff_initial     = undef,
  Optional[String[1]]                                  $backoff_max         = undef,
  Optional[String[1]]                                  $backoff_reset_after = undef,
  Optional[Variant[Integer[1], Enum['auto']]]          $replicas        = undef,
  Optional[Integer[1]]                                 $replicas_min    = undef,
  Optional[Integer[1]]                                 $replicas_max    = undef,
  Optional[Boolean]                                    $reloadable      = undef,
  Optional[String[1]]                                  $reload_signal   = undef,
  Optional[Array[String[1], 1]]                        $reload_command  = undef,
  Optional[Array[Enum['cpu', 'memory'], 1]]            $reload_on_change = undef,
  Optional[Hash[String[1], NotUndef]]                  $ready           = undef,
  Optional[Hash[String[1], NotUndef]]                  $log             = undef,
  Optional[Enum['fail', 'continue']]                   $on_boot_failure = undef,

  Hash[String[1], Data]                                $extra_config    = {},

  Optional[Stdlib::Absolutepath]                       $services_dir    = undef,
  Optional[Stdlib::Filemode]                           $config_file_mode = undef,

  # --- accepted-and-ignored (no zpinit equivalent; kept so supervisord
  #     hiera does not need stripping before migration) ---
  # supervisord runtime intent. zpinit derives this from `ensure` +
  # `manage_service` instead, so this is accepted-and-ignored (removal is
  # expressed as `ensure => absent`).
  Optional[Enum['running', 'stopped', 'removed', 'unmanaged']] $ensure_process = undef,
  Optional[Variant[Integer, String]]                  $numprocs_start          = undef,
  Optional[String]                                    $process_name            = undef,
  Optional[Variant[Integer, String]]                  $startsecs               = undef,
  Optional[Variant[Integer, String]]                  $startretries            = undef,
  Optional[String]                                    $exitcodes               = undef,
  Optional[Boolean]                                   $stopasgroup             = undef,
  Optional[Boolean]                                   $killasgroup             = undef,
  Optional[String]                                    $umask                   = undef,
  Optional[String]                                    $serverurl               = undef,
  Optional[Data]                                      $stdout_logfile_maxbytes = undef,
  Optional[Data]                                      $stdout_logfile_backups  = undef,
  Optional[Data]                                      $stdout_capture_maxbytes = undef,
  Optional[Data]                                      $stdout_events_enabled   = undef,
  Optional[Data]                                      $stderr_logfile_maxbytes = undef,
  Optional[Data]                                      $stderr_logfile_backups  = undef,
  Optional[Data]                                      $stderr_capture_maxbytes = undef,
  Optional[Data]                                      $stderr_events_enabled   = undef,
  Optional[Boolean]                                   $cfgreload               = undef,
) {
  include zpinit

  $dir       = pick($services_dir, $zpinit::services_dir)
  $file_mode = pick($config_file_mode, $zpinit::config_file_mode)

  # supervisord allows a single shell string; zpinit runs argv with no shell.
  if $command =~ String and $command =~ /[|&;<>$`*?]/ {
    warning("zpinit::service[${service_name}]: command '${command}' looks like it relies on a shell, but zpinit runs argv directly with no shell. Wrap it as ['sh', '-c', '...'] if you need shell features.")
  }
  $command_argv = zpinit::command_array($command)

  # Coerce loose supervisord booleans: hiera carries true/false/yes/no as real
  # booleans and 'true'/'false' as quoted strings. str2bool(String(...)) handles
  # both. autorestart additionally allows the literal 'unexpected'.
  $autostart_bool = $autostart ? {
    undef   => undef,
    default => str2bool(String($autostart)),
  }
  $autorestart_norm = $autorestart ? {
    undef        => undef,
    'unexpected' => 'unexpected',
    default      => str2bool(String($autorestart)),
  }

  # restart policy: explicit native $restart wins, else derive from supervisord autorestart.
  $restart_policy = $restart ? {
    undef   => $autorestart_norm ? {
      undef        => undef,
      true         => 'always',
      false        => 'never',
      'unexpected' => 'on-failure',
    },
    default => $restart,
  }

  $replica_count = pick_default($replicas, $numprocs)
  $work_dir      = pick_default($cwd, $directory)
  $stop_sig      = $stopsignal ? {
    undef   => undef,
    default => regsubst(upcase($stopsignal), '^SIG', ''),
  }
  $stop_to       = $stopwaitsecs ? {
    undef   => undef,
    default => "${stopwaitsecs}s",
  }

  # Per-service env. Mirrors supervisord precedence: $env_var (a hiera key
  # name, looked up as a hash) wins, then $program_environment, then
  # $environment. Values are coerced to strings (zpinit env is string->string).
  $env_in = $env_var ? {
    undef   => pick_default($program_environment, $environment, undef),
    default => lookup($env_var, Hash, 'hash', {}),
  }
  $env_map = $env_in ? {
    undef   => undef,
    default => $env_in.reduce({}) |$memo, $kv| { $memo + { $kv[0] => String($kv[1]) } },
  }

  # --- Log destinations and rotation ---
  # A service declared with no log parameter at all can take them from a
  # supervisord::programs-style hiera hash (zpinit::supervisord_programs_key),
  # for setups where the layer that turns supervisord::program into
  # zpinit::service does not pass them on. Anything set on the resource wins
  # as a whole: the two sources are never mixed.
  $log_params = {
    'stdout_logfile'          => $stdout_logfile,
    'stderr_logfile'          => $stderr_logfile,
    'redirect_stderr'         => $redirect_stderr,
    'stdout_logfile_maxbytes' => $stdout_logfile_maxbytes,
    'stdout_logfile_backups'  => $stdout_logfile_backups,
    'stderr_logfile_maxbytes' => $stderr_logfile_maxbytes,
    'stderr_logfile_backups'  => $stderr_logfile_backups,
  }.filter |$k, $v| { $v =~ NotUndef }
  $log_src = (empty($log_params) and $log =~ Undef and $zpinit::log_capable and $zpinit::supervisord_programs_key =~ NotUndef) ? {
    true    => pick(lookup($zpinit::supervisord_programs_key, Hash, 'hash', {})[$title], {}),
    default => $log_params,
  }

  # supervisord AUTO/NONE/syslog -> zpinit 'inherit'; a relative name is
  # resolved against supervisord's log directory, as supervisord did.
  $dests = ['stdout_logfile', 'stderr_logfile'].map |$key| {
    $log_src[$key] ? {
      undef                  => undef,
      /^(AUTO|NONE|syslog)$/ => 'inherit',
      /^\//                  => $log_src[$key],
      default                => "${zpinit::supervisord_log_path}/${log_src[$key]}",
    }
  }
  $stdout_dest = $dests[0]
  $merge_stderr = $log_src['redirect_stderr'] ? {
    undef   => false,
    default => str2bool(String($log_src['redirect_stderr'])),
  }
  # zpinit >= 0.10.0 has a keyword for "stderr follows stdout", which also
  # works when stdout is a default file or the container's stdout. Older
  # daemons only know paths, so there the stdout path is repeated.
  $stderr_dest = $merge_stderr ? {
    true    => $zpinit::log_capable ? {
      true    => 'stdout',
      default => $stdout_dest,
    },
    default => $dests[1],
  }

  # Rotation limits (zpinit >= 0.10.0). zpinit has one limit per service, so
  # stdout's value wins over stderr's. supervisord's KB/MB/GB are 1024-based;
  # zpinit spells those KiB/MiB/GiB.
  $maxbytes = pick_default($log_src['stdout_logfile_maxbytes'], $log_src['stderr_logfile_maxbytes'])
  $backups  = pick_default($log_src['stdout_logfile_backups'], $log_src['stderr_logfile_backups'])
  $rotation = $zpinit::log_capable ? {
    true    => {
      'max_size' => "${maxbytes}" ? {
        ''      => undef,
        default => regsubst("${maxbytes}", '^(\d+)\s*([KMG])B$', '\1\2iB', 'I'),
      },
      'backups'  => "${backups}" ? {
        ''      => undef,
        default => Integer($backups),
      },
    },
    default => {},
  }

  # Native $log hash overrides everything derived above.
  $log_table = $log ? {
    undef   => ({ 'stdout' => $stdout_dest, 'stderr' => $stderr_dest } + $rotation).filter |$k, $v| { $v =~ NotUndef },
    default => $log,
  }

  # Symlinks from a previous supervisor's log paths to this service's default
  # log files, for the streams that use the default. The link points AT the
  # file zpinit writes; zpinit refuses to write through a symlink.
  $log_dir = $zpinit::effective_log['dir']
  if $log_dir and $log =~ Undef {
    $links = {
      $zpinit::log_link_stdout => $stdout_dest ? {
        undef   => "${log_dir}/${service_name}.log",
        default => undef,
      },
      $zpinit::log_link_stderr => ($stderr_dest =~ Undef and $zpinit::effective_log['stderr'] != 'stdout') ? {
        true    => "${log_dir}/${service_name}.err.log",
        default => undef,
      },
    }
    $links.each |$pattern, $target| {
      if $pattern and $target {
        $link = sprintf($pattern, $service_name)
        $link_dir = dirname($link)
        if $ensure == 'present' and !defined(File[$link_dir]) {
          file { $link_dir: ensure => directory }
        }
        file { $link:
          ensure => $ensure ? {
            'absent' => 'absent',
            default  => 'link',
          },
          target => $target,
        }
      }
    }
  }

  $scalar_config = {
    'name'                => $service_name,
    'command'             => $command_argv,
    'cwd'                 => $work_dir,
    'user'                => $user,
    'group'               => $group,
    'restart'             => $restart_policy,
    'backoff_initial'     => $backoff_initial,
    'backoff_max'         => $backoff_max,
    'backoff_reset_after' => $backoff_reset_after,
    'stop_signal'         => $stop_sig,
    'stop_timeout'        => $stop_to,
    'reloadable'          => $reloadable,
    'replicas'            => $replica_count,
    'replicas_min'        => $replicas_min,
    'replicas_max'        => $replicas_max,
    'reload_signal'       => $reload_signal,
    'reload_command'      => $reload_command,
    'reload_on_change'    => $reload_on_change,
    # Always written: zpinit's own default is 'fail', and a Puppet-managed
    # container that ends at boot cannot be repaired by the agent inside it.
    'on_boot_failure'     => pick($on_boot_failure, $zpinit::on_boot_failure),
  # Drop undef AND empty-string: pick_default() (used for replicas/cwd above)
  # returns '' rather than undef when all of its args are unset, and an empty
  # `replicas = ""` / `cwd = ""` is rejected by zpinit's TOML loader.
  }.filter |$k, $v| { $v =~ NotUndef and $v != '' }

  $table_config = {
    'env'   => $env_map,
    'log'   => $log_table,
    'ready' => $ready,
  }.filter |$k, $v| { $v =~ NotUndef and $v != {} }

  $config = $scalar_config + $table_config + $extra_config

  $header = @("HEADER")
    # Managed by Puppet -- zpinit::service { '${service_name}': }
    # Local changes will be overwritten on the next puppet run.

    | HEADER

  $conf = sprintf('%s/%04d_%s.toml', $dir, $priority, $service_name)

  $file_ensure = $ensure ? {
    'absent' => 'absent',
    default  => 'file',
  }

  file { $conf:
    ensure  => $file_ensure,
    owner   => 'root',
    group   => 'root',
    mode    => $file_mode,
    content => $file_ensure ? {
      'absent' => undef,
      default  => "${header}${zpinit::to_toml($config)}",
    },
  }

  # Only declare a service resource when explicitly asked. `manage_service`
  # controls whether a Puppet Service[name] is declared (so other modules can
  # notify/require it) -- NOT whether zpinit reacts to a file change. By default
  # the define writes the TOML only; the running state is owned elsewhere (an
  # upstream Service[X] flipped to provider => zpinit, or the site `services`
  # hash), which avoids duplicate Service declarations.
  if $manage_service {
    if $ensure == 'absent' {
      # Stop the running process, then remove its definition file.
      service { $service_name:
        ensure   => stopped,
        provider => 'zpinit',
      }
      Service[$service_name] -> File[$conf]
    } else {
      service { $service_name:
        ensure   => $service_ensure,
        enable   => pick($autostart_bool, true),
        provider => 'zpinit',
      }
      if $service_ensure == 'running' {
        # Config edits trigger a reload (provider: reread + scoped update / restart).
        File[$conf] ~> Service[$service_name]
      } else {
        File[$conf] -> Service[$service_name]
      }
    }
    if $zpinit::upgrade_in_place {
      # zpinit refuses an in-place upgrade while a service file on disk is not
      # the running config, so the upgrade waits for this service's reload.
      # (Without a Service the same order follows from zpinit::reload.)
      [File[$conf], Service[$service_name]] -> Exec['zpinit-upgrade']
    }
  } else {
    # No Puppet Service is declared here, but a written/changed/removed TOML
    # still has to be loaded into zpinit's running set -- zpinit does not watch
    # its config dir during a run. Notify a shared global `zpctl update` on any
    # change so the service starts/stops/restarts in the same run instead of
    # waiting for the next zpinit restart. (With manage_service => true the
    # Service provider performs the reload, so this path is not needed there.)
    include zpinit::reload
    File[$conf] ~> Class['zpinit::reload']
  }
}
