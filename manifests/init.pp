# @summary Configure defaults and declare zpinit services from data (hiera).
#
# This class holds the module-wide defaults consumed by `zpinit::service`
# (`services_dir`, `config_file_mode`) and turns a hash of service
# definitions into `zpinit::service` resources -- the data-driven equivalent
# of supervisord's `programs` hash.
#
# Migrating a supervisord hiera layout is usually a key rename:
#
#   # before
#   supervisord::programs:
#     myapp:
#       command: '/usr/bin/myapp --serve'
#       autorestart: true
#       user: 'app'
#       directory: '/srv/app'
#       environment:
#         LOG_LEVEL: 'info'
#
#   # after
#   zpinit::services:
#     myapp:
#       command: '/usr/bin/myapp --serve'
#       autorestart: true
#       user: 'app'
#       directory: '/srv/app'
#       environment:
#         LOG_LEVEL: 'info'
#
# The inner parameter names are shared with `supervisord::program`; keys with
# no zpinit equivalent are accepted and ignored (see `zpinit::service`).
#
# @param services_dir
#   Directory zpinit loads service TOMLs from. Matches zpinit's default.
# @param config_file_mode
#   Mode for the generated TOML files.
# @param purge
#   When true, unmanaged files in `services_dir` are removed. DANGEROUS in
#   images that bake in service TOMLs (ssh, cron, ...): those would be deleted
#   unless also declared here. Leave false unless Puppet owns the whole dir.
# @param services
#   Hash of `zpinit::service` definitions, keyed by service name. Typically
#   supplied from hiera (`zpinit::services:`).
# @param on_boot_failure
#   Default for every `zpinit::service` that does not set its own
#   `on_boot_failure`: what a service failing its start at container boot does
#   to the container. `continue` (the default here) logs the failure and
#   boots the remaining services, so the container stays up and the agent
#   inside it can repair what was missing. `fail` is zpinit's own default:
#   the remaining services are stopped and zpinit exits, which under a
#   restart policy is a container that restarts in a loop. Needs zpinit >=
#   0.6.0. Service files not written by this module (baked into the image)
#   are not affected.
# @param manage_package
#   Master switch for managing the `zpinit`/`zpctl` binaries. When true (the
#   default) and `version` is set, the `zpinit::install` class is declared to
#   install/update them. Set false to keep Puppet's hands off the binaries
#   (e.g. a node whose image bakes them in) even when a broader hiera layer sets
#   `version`. With `version` unset, nothing is installed regardless.
# @param version
#   When set (e.g. `'0.5.1'`, or `'latest'` to track the newest release) and
#   `manage_package` is true, install/update the `zpinit` and `zpctl` binaries
#   from GitHub releases: each binary's `--version` is checked and, on mismatch
#   or absence, the checksum-verified release asset is downloaded for the node's
#   architecture. A concrete version checks with no network access; `'latest'`
#   costs one redirect HEAD per run (not the rate-limited API). Leave `undef`
#   (default) to leave the binaries baked into the image untouched. See
#   `zpinit::install`.
# @param upgrade
#   When true (the default) and Puppet installs the binaries (`version` set,
#   `manage_package` true), a new `zpinit` binary is also put into service:
#   the zpinit running as PID 1 is switched to it in place with `zpctl
#   upgrade`, without restarting the container or any service. Needs zpinit
#   >= 0.11.0 both running and as the target; below that, and with `false`,
#   the new binary takes effect when the container next starts.
# @param checksums_sha256
#   SHA-256 of the `checksums.txt` of the release named by `version`. When
#   set, a download is only accepted if the `checksums.txt` it comes with has
#   exactly this hash. Without it the binary is still checked against
#   `checksums.txt`, but that file is fetched from the same place as the
#   binary, which catches a broken download and not a tampered release or
#   mirror. One value covers both binaries and both architectures. It has to
#   be changed together with `version` and cannot be combined with `'latest'`.
# @param completion
#   When true (the default), interactive bash shells get Tab completion for
#   `zpctl`: commands, options and the names of the running services. The
#   script that `zpctl completion bash` prints is kept in
#   `/etc/zpctl-completion.bash` and loaded by a line in the system-wide
#   bashrc. Needs `zpctl` >= 0.12.0; with an older one nothing is written and
#   nothing fails. See `zpinit::completion`.
# @param bin_dir
#   Directory the binaries are installed into when `version` is set.
# @param download_base_url
#   Release-download base URL (no tag) for `version` installs. Override for an
#   internal mirror.
# @param config_file
#   Path of zpinit's globals file. Only managed when `log` or `globals` is
#   non-empty; Puppet then owns the WHOLE file.
# @param globals
#   Extra top-level keys/tables for `zpinit.toml` (e.g. `boot_timeout`,
#   `env`), rendered verbatim. See zpinit's docs/configuration.md.
# @param log
#   The `[log]` table of `zpinit.toml`: `dir` (every service without its own
#   log destination writes `<dir>/<name>.log` and `<dir>/<name>.err.log`
#   instead of the container's stdout/stderr), `stderr` (`'stdout'` merges
#   stderr into stdout by default), and the rotation defaults `max_size`,
#   `max_age`, `backups`, `compress`. Needs zpinit >= 0.10.0 running as PID 1;
#   on anything older it is held back (with a warning) because that daemon
#   rejects the keys.
# @param log_link_stdout
# @param log_link_stderr
#   sprintf patterns (`%s` = service name) for symlinks that point at a
#   service's default log files under `log['dir']`, so tooling that reads a
#   previous supervisor's paths keeps working, e.g.
#   `'/var/log/supervisor/program_%s.log'`. Only created for services that
#   use the default destination.
# @param supervisord_programs_key
#   Hiera key of a `supervisord::programs`-style hash. When set, a
#   `zpinit::service` that was declared without any log parameter takes
#   `stdout_logfile`, `stderr_logfile`, `redirect_stderr` and the
#   `*_logfile_maxbytes`/`*_logfile_backups` values from that hash's entry of
#   the same name. For fleets where a dispatch layer turns
#   `supervisord::program` into `zpinit::service` without passing those on.
# @param supervisord_log_path
#   Directory a relative `stdout_logfile`/`stderr_logfile` is resolved
#   against, as supervisord did.
class zpinit (
  Stdlib::Absolutepath           $services_dir      = '/etc/zpinit/services',
  Stdlib::Absolutepath           $config_file       = '/etc/zpinit/zpinit.toml',
  Hash[String[1], Data]          $globals           = {},
  Hash[String[1], Data]          $log               = {},
  Optional[String[1]]            $log_link_stdout   = undef,
  Optional[String[1]]            $log_link_stderr   = undef,
  Optional[String[1]]            $supervisord_programs_key = undef,
  Stdlib::Absolutepath           $supervisord_log_path     = '/var/log/supervisor',
  Stdlib::Filemode               $config_file_mode  = '0644',
  Boolean                        $purge             = false,
  Hash[String[1], Hash]          $services          = {},
  Enum['fail', 'continue']       $on_boot_failure   = 'continue',
  Boolean                        $manage_package    = true,
  Optional[String[1]]            $version           = undef,
  Boolean                        $upgrade           = true,
  Optional[Pattern[/\A[0-9a-f]{64}\z/]] $checksums_sha256 = undef,
  Boolean                        $completion        = true,
  Stdlib::Absolutepath           $bin_dir           = '/usr/local/bin',
  String[1]                      $download_base_url = 'https://github.com/0ploy/zpinit/releases/download',
) {
  # `zpctl upgrade` arrived in zpinit 0.11.0 and needs it on both sides: the
  # running daemon has to know the verb, and the new binary has to pass its
  # pre-flight check, which an older one cannot. Anything else keeps the old
  # behavior (new binary on disk, in effect after the next container start)
  # instead of failing every run on an upgrade that can never succeed.
  # zpinit::service reads this to order its Service before the upgrade.
  $upgrade_in_place = ($upgrade and $manage_package and $version =~ NotUndef
    and $facts['zpinit_version'] =~ String
    and versioncmp($facts['zpinit_version'], '0.11.0') >= 0
    and ($version == 'latest' or versioncmp(regsubst(String($version), '^v', ''), '0.11.0') >= 0))

  if $manage_package and $version {
    class { 'zpinit::install':
      version           => $version,
      bin_dir           => $bin_dir,
      download_base_url => $download_base_url,
      upgrade           => $upgrade_in_place,
      checksums_sha256  => $checksums_sha256,
    }
  }

  if $completion {
    class { 'zpinit::completion':
      bin_dir => $bin_dir,
    }
    # The script comes from zpctl itself, so a zpctl installed in this run has
    # to be in place first. Only the zpctl install, not the whole install
    # class: a refused in-place upgrade must not hold the completion back.
    if $manage_package and $version {
      Exec['zpinit-install-zpctl'] -> Class['zpinit::completion']
    }
  }

  # Log files, `stderr = "stdout"` and rotation arrived in zpinit 0.10.0. An
  # older daemon rejects those keys ("unknown keys"): in zpinit.toml that fails
  # every reload and the next container start, so they are only written once
  # the RUNNING zpinit is new enough. A node that gets its binary from this
  # run picks them up on the first run after its container restarted.
  $log_capable = $facts['zpinit_version'] =~ String and versioncmp($facts['zpinit_version'], '0.10.0') >= 0
  if !$log_capable and (!empty($log) or $supervisord_programs_key) {
    warning("zpinit: log settings need zpinit >= 0.10.0 running as PID 1 (found: ${pick($facts['zpinit_version'], 'none')}); holding them back")
  }
  $effective_log = $log_capable ? {
    true    => $log,
    default => {},
  }

  $globals_config = $globals + { 'log' => $effective_log }.filter |$k, $v| { $v != {} }
  if !empty($globals_config) {
    include zpinit::reload
    file { $config_file:
      ensure  => file,
      owner   => 'root',
      group   => 'root',
      mode    => $config_file_mode,
      content => "# Managed by Puppet -- class zpinit\n# Local changes will be overwritten on the next puppet run.\n\n${zpinit::to_toml($globals_config)}",
      # Changed log defaults change every service's effective config, so this
      # reload restarts the services they apply to.
      notify  => Class['zpinit::reload'],
    }
  }

  if $purge {
    file { $services_dir:
      ensure  => directory,
      recurse => true,
      purge   => true,
      force   => true,
    }
  }

  $services.each |$name, $params| {
    zpinit::service { $name:
      * => $params,
    }
  }
}
