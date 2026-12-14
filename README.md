# zpinit_provider

A Puppet [service](https://puppet.com/docs/puppet/latest/types/service.html)
provider for [zpinit](https://github.com/0ploy/zpinit), the single static Go
binary that runs as PID 1 in ScaleCommerce Docker images (replacing tini,
`docker-entrypoint.sh`, supervisord, and PM2).

It lets existing Puppet code that expects a `service { ... }` resource manage
zpinit-supervised processes inside a container, the same way the
[supervisor provider](https://github.com/dskad/puppet-supervisor_provider)
does for supervisord. State names and verbs map onto `zpctl`.

The module ships two layers:

1. **`zpinit::service`** (defined type) — writes the service's
   `services/*.toml`. By default it manages **only the TOML file**; set
   `manage_service => true` to also declare the matching `service { …: provider
   => zpinit }` for standalone services with no upstream module. Its parameters
   mirror [`supervisord::program`](https://github.com/ghoneycutt/puppet-module-supervisord),
   so a hiera `supervisord::programs` hash usually migrates by renaming the
   top-level key to `zpinit::services`. **Use this for new code and for
   migrating off supervisord.** See [Managing service definitions](#managing-service-definitions).
2. **The `zpinit` service provider** — the low-level `service { …: provider =>
   zpinit }` that drives runtime state via `zpctl`. Use it directly only when
   you manage the TOML yourself (a `file` resource, or baked into the image).

> **Module name.** Because of `zpinit::service` and the `zpinit::*` functions,
> this module must be deployed under the directory name **`zpinit`** (its
> Forge name is `zeroploy-zpinit`). The bare service provider works regardless
> of the directory name, but the manifests and functions do not.

## Requirements

- **zpinit >= 0.6.0.** The provider relies on `zpctl status --json`,
  `zpctl resolve`, scoped `zpctl update NAME`, `zpctl start --wait`, and the
  stable exit-code taxonomy, all introduced in 0.5.0. `zpinit::service`
  writes `on_boot_failure` into every service file, a key that arrived in
  0.6.0 and that an older zpinit rejects.
- `zpctl` on the agent's `PATH`.
- The agent runs as zpinit's UID (root in a normal container): the control
  socket is gated by `SO_PEERCRED`.

## Installing the binaries

The binaries normally ship baked into the image. To have Puppet pin them to a
specific version (and update them when it drifts), set `zpinit::version`:

```yaml
# hiera
zpinit::version: '0.5.1'           # a concrete version (leading 'v' accepted), or 'latest'
# zpinit::checksums_sha256: '<sha256 of that release's checksums.txt>' # recommended; see "Pinning the checksum"
# zpinit::manage_package: true                                        # default; false keeps Puppet off the binaries
# zpinit::upgrade: true                                               # default; false leaves the running PID 1 alone
# zpinit::completion: true                                            # default; false leaves bash completion alone
# zpinit::bin_dir: '/usr/local/bin'                                   # default
# zpinit::download_base_url: 'https://github.com/0ploy/zpinit/releases/download'  # internal mirror override
```

With `include zpinit`, each of `zpinit` and `zpctl` has its installed
`--version` checked; on mismatch or absence the **checksum-verified** release
asset for the node's architecture (`*-linux-amd64` / `*-linux-arm64`) is
downloaded and installed atomically. Left unset (the default) the binaries are
left untouched. Requires `curl` and `sha256sum` on the node.

A concrete version is checked **without any network access**. Set
`zpinit::version: 'latest'` to track the newest release instead: each run
resolves it via GitHub's `releases/latest` redirect - a single HEAD request (no
token, and not the rate-limited JSON API) - and the node auto-upgrades when a
new release lands. Use a pinned version for reproducible builds; use `latest`
for always-current dev/edge nodes.

`zpctl` is a client, so its update is effective immediately. A new `zpinit`
binary on disk is not yet what runs as PID 1; "Upgrading the running zpinit in
place" covers that.

### Pinning the checksum

The download is always checked against the release's `checksums.txt`. That
file comes from the same place as the binary, so the check catches a broken or
truncated download, not a release or mirror that someone tampered with: whoever
can replace the binary there can replace `checksums.txt` too.

`zpinit::checksums_sha256` closes that gap with a value that comes from you:

```yaml
zpinit::version: '0.11.0'
zpinit::checksums_sha256: '<64 hex characters>'
```

It is the SHA-256 of that release's `checksums.txt`, so one value covers both
binaries and both architectures:

```sh
curl -fsSL https://github.com/0ploy/zpinit/releases/download/v0.11.0/checksums.txt | sha256sum
```

Take it once, from a machine and at a time you trust (ideally compare it with
the `checksums.txt` of the release workflow run), and commit it next to the
version. A download whose `checksums.txt` has another hash is rejected before
the binary is fetched, the run fails and nothing is installed.

- **Change it together with `zpinit::version`.** A new version with the old
  value fails the run until both match.
- **Not with `'latest'`.** A pinned value belongs to one release; the
  combination is a compile error.
- **It guards downloads only.** A binary that already reports the target
  version (baked into the image, or installed by an earlier run) is not
  downloaded and so not checked again.

### Upgrading the running zpinit in place

When the installed `zpinit` binary differs from the one running as PID 1, the
same run switches PID 1 to it with `zpctl upgrade`: zpinit stays PID 1, no
service is restarted, every service keeps its PID. A node therefore follows
`zpinit::version` without a container restart.

- **Needs zpinit >= 0.11.0 on both sides**, the running one (the
  `zpinit_version` fact) and the target version. Below that the module does
  what it did before: the binary on disk is replaced and takes effect on the
  next container start. A node still on 0.10.x is restarted once to get onto
  0.11.0; every later version arrives in place.
- **It runs last.** zpinit refuses an upgrade while a service file on disk is
  not the running config, so the upgrade is ordered after the run's `zpctl
  update` and after the `Service` of every `zpinit::service`. While services
  that this run changed are still starting it waits and retries for up to a
  minute.
- **A refused upgrade fails the run and is retried on the next one.** The
  failure carries zpinit's reason. Nothing was changed in that case and every
  service is as it was; see "`zpctl upgrade` was refused" in zpinit's
  `docs/troubleshooting.md`. The usual cause is a service file that was edited
  outside Puppet and not applied (`zpctl reread` shows it).
- **If the new binary cannot take over**, zpinit hands PID 1 back to the
  previous one and the run fails with `upgrade failed and was rolled back`.
  Pin `zpinit::version` back to the running version, otherwise every run
  tries again.
- **The image still needs the new version.** An upgrade changes the running
  container only; a container started from an image with an older zpinit
  starts that one, and Puppet upgrades it again on its first run.
- **Opt out** with `zpinit::upgrade: false`: the binary on disk is still kept
  at `zpinit::version`, PID 1 is left alone until the container restarts.

## Tab completion for zpctl

With `include zpinit`, interactive bash shells on the node get Tab completion
for `zpctl`: commands, their options, and the names of the running services
(`zpctl stop wor<Tab>`), which `zpctl` asks from the running zpinit when Tab is
pressed.

- **What Puppet manages.** The script that `zpctl completion bash` prints is
  kept in `/etc/zpctl-completion.bash`, and one line in `/etc/bash.bashrc`
  (`/etc/bashrc` on the RedHat family) loads it. On Alpine the script goes to
  `/etc/bash/zpctl-completion.sh`, which bash there sources by itself. A
  `docker exec -it ... bash` is not a login shell, which is why it is not a
  file in `/etc/profile.d`.
- **Needs `zpctl` >= 0.12.0** on the node, baked into the image or installed
  through `zpinit::version`. With an older `zpctl` nothing is written and the
  run does not fail; the node gets the script on the first run after `zpctl`
  was updated, in the same run when Puppet does the update.
- **The script follows `zpctl`.** It is written again whenever the installed
  `zpctl` prints a different one.
- **No bash-completion package needed**, bash 4 or newer is enough.
- **Opt out** with `zpinit::completion: false`. That stops managing it; a
  script and bashrc line from an earlier run stay where they are.

## Managing service definitions

`zpinit::service` writes the service TOML under `$zpinit::services_dir`
(default `/etc/zpinit/services`). By default it manages **only the file** —
the running state is owned elsewhere (an upstream module's `Service[X]` flipped
to `provider => zpinit`, the site-level `services` hash, or zpinit autostart),
so the define never collides with a `Service` another module already declares.
Set `manage_service => true` to also declare and supervise the service from the
same resource:

```puppet
zpinit::service { 'nginx':
  command        => ['/usr/sbin/nginx', '-g', 'daemon off;'],
  user           => 'www-data',
  autorestart    => true,                    # -> restart = "always"
  manage_service => true,                    # also declare Service[nginx], provider => zpinit
  environment    => { 'TZ' => 'UTC' },
  ready          => {
    'command'  => ['curl', '-sf', 'http://localhost/'],
    'interval' => '200ms',
    'timeout'  => '10s',
  },
}
```

That renders `/etc/zpinit/services/0050_nginx.toml` and, because
`manage_service => true`, declares `service { 'nginx': ensure => running,
provider => zpinit }`, with the file `~>` notifying the service so edits trigger
a `zpctl` reload. Omit `manage_service` (the default) when an upstream module
already declares `Service[nginx]` — then only the TOML is written and you flip
that existing service's provider to `zpinit` separately.

### From hiera

Declare `class { 'zpinit': }` (or `include zpinit`) and feed it a hash —
the data-driven equivalent of supervisord's `programs`:

```yaml
# hiera
zpinit::services:
  nginx:
    command: '/usr/sbin/nginx -g "daemon off;"'   # string is shell-split
    user: 'www-data'
    autorestart: true
  worker:
    command: ['/usr/bin/worker', '--queue', 'default']
    numprocs: 4                                    # -> replicas = 4
    environment:
      LOG_LEVEL: 'info'
```

`include zpinit` is all that's needed — no `site.pp` glue, no
`create_resources`/`ensure_resources`. The class collects `zpinit::services`
via automatic parameter lookup and iterates it into `zpinit::service`
resources.

**Layered data merges across the whole hierarchy.** The module ships
`data/common.yaml` with `lookup_options` setting `merge: hash` for
`zpinit::services`, so definitions spread across hiera layers (per-node, role,
common, …) are merged rather than first-layer-wins. This reproduces the old
`hiera_hash('supervisord::programs', {})` behavior — a node-level service hash
adds to (and overrides keys in) the common/role-level hashes. To override just
individual attributes per layer instead of replacing a service's whole hash,
set `merge: deep` for the key in your own hiera (your data outranks the
module's). No change to the Puppet server's `hiera.yaml` is required for any of
this — module data is consulted as the lowest-priority layer automatically.

### A service that cannot start at container boot

zpinit's own default is strict: when a service cannot be started while the
container boots (its working directory or binary is missing, or its `[ready]`
probe never passes), zpinit stops the services it already started and exits.
Under a restart policy that is a container restarting in a loop, and nothing
inside it, the Puppet agent included, gets the chance to repair what was
missing.

This module therefore writes `on_boot_failure = "continue"` into every service
file it manages: the failure is logged, the service ends up `FATAL`, and the
rest of the container comes up. That is also what supervisord did.

```yaml
# hiera
zpinit::on_boot_failure: 'continue'   # default; 'fail' restores zpinit's own behavior
zpinit::services:
  database:
    command: ['/usr/sbin/mysqld']
    on_boot_failure: 'fail'           # this one must be up, or the container should not be
```

- The per-service parameter wins over `zpinit::on_boot_failure`, and an
  `on_boot_failure` key in `extra_config` wins over both.
- Only the container's boot looks at it. A service that crashes later, or one
  that a reload adds, never ends the container either way.
- zpinit starts services one after the other, so the services after the
  failed one in filename order start once it has given up: after five failed
  starts, about 15 seconds with zpinit's default backoff.
- The failed service stays `FATAL` until something starts it again
  (`zpctl start NAME`, or a watchdog that does).
- Service files this module does not write, such as the ones baked into an
  image, keep whatever they say.
- **Changing it restarts the service once.** zpinit restarts a service whose
  configuration changed, and `fail` to `continue` (or back) is such a change.
  That includes the first run with a module version that writes the key:
  every managed service goes from zpinit's default `fail` to `continue`.
  Services that already carried `on_boot_failure: continue` in `extra_config`
  are not touched. To put that restart off, set `zpinit::on_boot_failure:
  'fail'` first: writing zpinit's own default changes nothing for a running
  service, and switching to `continue` later is the restart, at a time you
  pick.

### Migrating from `supervisord::program`

`zpinit::service` accepts `supervisord::program`'s parameter names and maps
them onto zpinit's schema. In most cases migration is renaming the hiera key
`supervisord::programs` → `zpinit::services` (and dropping the `supervisord`
class).

The old `site.pp` glue that fanned the hash out into resources —

```puppet
# before (supervisord)
ensure_resources('supervisord::program', hiera_hash('supervisord::programs', {}))
```

— is no longer needed. `include zpinit` does the collection, and the module's
`merge: hash` `lookup_options` (see [From hiera](#from-hiera)) replaces what
`hiera_hash` did for the cross-layer merge:

```puppet
# after (zpinit)
include zpinit
```

Parameter mapping:

| `supervisord::program` | zpinit TOML | notes |
| --- | --- | --- |
| `command` (String) | `command` (argv array) | shell-word-split; wrap shell pipelines as `['sh','-c','…']` |
| `ensure` | file `ensure` | `absent` removes the TOML |
| `ensure_process` | *(accepted, ignored)* | zpinit derives state from `ensure` + `manage_service`; express removal as `ensure => absent` |
| `autorestart` | `restart` | `true`→`always`, `false`→`never`, `'unexpected'`→`on-failure` |
| `autostart` | service `enable` | `false` parks the service `.disabled` |
| `numprocs` | `replicas` | |
| `priority` | filename prefix | `0050_<name>.toml`; lower starts earlier |
| `stopsignal` | `stop_signal` | `SIG` prefix optional |
| `stopwaitsecs` | `stop_timeout` | `→ "<n>s"` |
| `user` | `user` | |
| `directory` | `cwd` | |
| `environment` / `program_environment` / `env_var` | `[env]` | values stringified |
| `redirect_stderr` | `[log].stderr = "stdout"` | stderr follows stdout (zpinit >= 0.10.0; older daemons get the stdout path repeated) |
| `stdout_logfile` / `stderr_logfile` | `[log].stdout` / `[log].stderr` | `AUTO`/`NONE`/`syslog` → `inherit`; a relative name is resolved against `zpinit::supervisord_log_path` |
| `stdout_logfile_maxbytes` / `stderr_logfile_maxbytes` | `[log].max_size` | zpinit >= 0.10.0; one limit per service, stdout's wins; `50MB` becomes `50MiB` (supervisord sizes are 1024-based) |
| `stdout_logfile_backups` / `stderr_logfile_backups` | `[log].backups` | zpinit >= 0.10.0; stdout's wins |

**Accepted but ignored** (no zpinit equivalent, kept so existing data needn't
be stripped): `numprocs_start`, `process_name`, `startsecs`, `startretries`,
`exitcodes`, `stopasgroup`, `killasgroup`, `umask`, `serverurl`, `cfgreload`,
and the `stdout_*`/`stderr_*` capture/events knobs.

**zpinit-native extras** (beyond supervisord): `restart`, `backoff_initial` /
`backoff_max` / `backoff_reset_after`, `replicas` (`Integer` or `'auto'`) /
`replicas_min` / `replicas_max`, `reload_signal` / `reload_command` /
`reload_on_change`, `reloadable`, `group`, `cwd`, `ready`, `log`,
`on_boot_failure` (see
[A service that cannot start at container boot](#a-service-that-cannot-start-at-container-boot)),
and an `extra_config` hash merged verbatim into the TOML for anything
unmodelled.

## Using the bare provider

The provider on its own drives **runtime state** (`status` / `start` / `stop`
/ `restart`) and **boot-time enablement** (the `.disabled` convention) but does
**not** write TOML. Manage the file yourself and `notify` the service:

```puppet
file { '/etc/zpinit/services/20_nginx.toml':
  ensure  => file,
  content => template('profile/nginx.toml.erb'),
  notify  => Service['nginx'],
}

service { 'nginx':
  ensure   => running,
  enable   => true,
  provider => zpinit,
  require  => File['/etc/zpinit/services/20_nginx.toml'],
}
```

## Log files and rotation

Needs zpinit >= 0.10.0. By default zpinit services write to the container's
stdout/stderr. The `zpinit` class can give every service a log file, rotate
it, and keep a previous supervisor's log paths working:

```yaml
# hiera
zpinit::log:
  dir: /var/log/zpinit      # <dir>/<name>.log and <dir>/<name>.err.log per service
  max_size: 50MiB           # rotation defaults (these are zpinit's own defaults)
  backups: 10
  max_age: 24h              # optional: also rotate by time
  compress: true            # optional: gzip rotated copies
  # stderr: stdout          # optional: merge stderr into stdout by default

# Symlinks from the old supervisord paths to the files above (%s = service name).
zpinit::log_link_stdout: '/var/log/supervisor/program_%s.log'
zpinit::log_link_stderr: '/var/log/supervisor/program_%s.error'

# Take per-program log settings from existing supervisord data.
zpinit::supervisord_programs_key: 'supervisord::programs'
```

- **`zpinit::log`** is written as the `[log]` table of `/etc/zpinit/zpinit.toml`.
  Setting it (or `zpinit::globals`, for any other top-level key) makes Puppet
  own that whole file.
- **A service's own log settings win.** `stdout_logfile` / `stderr_logfile` /
  `redirect_stderr` or a native `log` hash on a `zpinit::service` replace the
  default file for that stream, and no symlink is created for it.
- **`supervisord_programs_key`** is for setups where a dispatch layer turns
  `supervisord::program` into `zpinit::service` without passing the log
  parameters on. A `zpinit::service` declared with no log parameter at all then
  reads `stdout_logfile`, `stderr_logfile`, `redirect_stderr` and the
  `*_logfile_maxbytes` / `*_logfile_backups` values from the hiera entry of the
  same name. It only sees programs defined in that hiera hash, not ones
  declared in Puppet code with explicit parameters.
- **The symlinks point at the files zpinit writes.** The reverse does not
  work: zpinit refuses to write through a symlink. A regular file already at
  the link path (an old log on a migrated node) is replaced by the link.
- **Version guard.** The `zpinit_version` fact reports the zpinit running as
  PID 1. Below 0.10.0 the class holds all of the above back and warns, because
  an older daemon rejects the keys. A node that gets its 0.10.0 binary from
  `zpinit::version` picks the settings up on the first run after its container
  was restarted.
- **Rollout restarts services.** Changing a service's log destination or limits
  changes its config, so the `zpctl update` of that run restarts every service
  that gets a new log file. Plan the first rollout accordingly.

## Behavior mapping

| Puppet | zpctl |
| --- | --- |
| `status` | `zpctl status --json NAME` -> `RUNNING` is `running`, anything else (or unknown service) is `stopped` |
| `ensure => running` (`start`) | enable first if disabled, then `zpctl start --wait NAME` (blocks until ready; FATAL fails) |
| `ensure => stopped` (`stop`) | `zpctl stop NAME` |
| `restart` / refresh | config changed (per `zpctl reread`) -> `zpctl update NAME` + `start --wait`; else `zpctl restart --wait NAME` |
| `enable => true` | `zpctl resolve NAME`, rename `*.toml.disabled` -> `*.toml`, `zpctl update NAME` |
| `enable => false` | `zpctl resolve NAME`, rename `*.toml` -> `*.toml.disabled`, `zpctl update NAME` |

The provider locates a service's source file with `zpctl resolve`, so it never
reimplements zpinit's name resolution (numeric prefix stripping, `name=`
override, `.disabled` skipping).

### Readiness verification

`start` and `restart` use `zpctl ... --wait`, which returns only once the
service is `RUNNING` and its `[ready]` probe has passed, or exits non-zero when
the service reaches a terminal/FATAL state. A service that crash-loops is
reported to Puppet as a failure rather than being mistaken for converged.

## Control socket

The provider shells out to `zpctl` and is socket-agnostic. `zpctl` resolves the
socket as `--socket PATH`, then `$ZPINIT_SOCKET`, then `/run/zpinit.sock`. For a
non-default socket, set `ZPINIT_SOCKET` in the agent's environment.

## Limitations

- **Disabled services are invisible to `status`.** zpinit's loader skips
  `*.disabled` files, so they never appear in `zpctl status`. Enablement is
  resolved per-resource via `zpctl resolve`, which scans the directory fresh.
- **Replicas collapse to one logical service.** A service with `replicas > 1`
  reports `running` if any replica is `RUNNING`. The provider cannot target an
  individual `NAME/N` replica.
- **`enable => false` with `ensure => running` is contradictory.** A `.disabled`
  file is not in zpinit's running set, so it cannot be started. Avoid combining
  them.
- **`update` scoping.** Toggling one service applies a scoped
  `zpctl update NAME`, so it cannot incidentally start or stop unrelated
  services. Global `[env]` changes in `zpinit.toml` are deferred by scoped
  updates; apply those out of band with a bare `zpctl update`.
- **No shell in `command`.** zpinit execs argv directly. A string `command`
  is shell-word-split (quotes honoured), but pipes / `&&` / redirects / `$VAR`
  need an explicit `['sh', '-c', '…']`; `zpinit::service` warns when it spots
  shell metacharacters in a string command.
- **Changing `priority` orphans the old file.** The priority is encoded in the
  filename (`0050_<name>.toml`); changing it writes a new file and leaves the
  old one behind. Set `zpinit::purge => true` (Puppet owns the whole
  `services/` dir) or remove the stale file out of band. **`purge` deletes any
  TOML not declared in Puppet — do not enable it on images that bake in
  service files (ssh, cron, …) unless those are declared too.**
- **`zpinit.toml` is all or nothing.** It is only managed when `zpinit::log`
  or `zpinit::globals` is set, and then Puppet owns the whole file: keys an
  image baked into it must be repeated in `zpinit::globals`.

## Development

```sh
# The module dir must be named `zpinit` on the modulepath.
puppet apply --modulepath=<dir-containing-the-zpinit-module> examples/service.pp
```

Run the Ruby functions' logic check (no Puppet required):

```sh
ruby -c lib/puppet/functions/zpinit/to_toml.rb
```

rspec unit tests are not included in this initial release.

## License

MIT.
