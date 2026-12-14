## v0.10.0

### Features

- **A service that cannot start at container boot no longer ends the container.** zpinit's own default for `on_boot_failure` is `fail`: a service that cannot be started while the container boots (missing working directory or binary, a `[ready]` probe that never passes) makes zpinit stop everything and exit, and under a restart policy the container then restarts in a loop that the Puppet agent inside it never gets to repair. `zpinit::service` did not write the key, so every service it managed had that behavior. It now writes `on_boot_failure = "continue"` by default: the failure is logged, the service ends up `FATAL`, and the remaining services start once it has given up (about 15 seconds with zpinit's default backoff). The new `zpinit::on_boot_failure` sets the default for all services and the new `on_boot_failure` parameter of `zpinit::service` sets it for one; `fail` restores zpinit's behavior. A key in `extra_config` still wins. Service files the module does not write, such as the ones baked into an image, are not affected.
- **Rolling this out restarts each managed service once.** zpinit restarts a service whose configuration changed, and going from its default `fail` to `continue` is such a change, so the first run with this version restarts all services the module manages on that node. Services that already set `on_boot_failure: continue` through `extra_config` render the same file as before and are not touched. Where that restart has to wait for a maintenance window, set `zpinit::on_boot_failure: 'fail'` for those nodes before updating: the key is then written with zpinit's own default, which changes nothing for the running services and restarts none. Switching it to `continue` later is the restart, at a time you pick.
- **The module now needs zpinit >= 0.6.0** (was 0.5.0), the release that introduced `on_boot_failure`. An older zpinit rejects the key.

## v0.9.0

### Features

- **Tab completion for `zpctl` (zpctl >= 0.12.0).** With `include zpinit`, interactive bash shells on the node complete `zpctl` commands, their options and the names of the running services. The module keeps the script that `zpctl completion bash` prints in `/etc/zpctl-completion.bash` and loads it with one line in the system-wide bashrc (`/etc/bash.bashrc`, `/etc/bashrc` on the RedHat family; on Alpine the script goes to `/etc/bash/`), so it also works in a `docker exec -it ... bash`, which is not a login shell. The script is taken from the installed `zpctl` and written again when a new `zpctl` prints a different one. A node whose `zpctl` is older than 0.12.0 gets no script and no failure, and picks it up on the first run after the update. `zpinit::completion: false` turns it off.

## v0.8.0

### Features

- **The running zpinit is upgraded in place (zpinit >= 0.11.0).** With `zpinit::version` set, a run that finds the installed `zpinit` binary different from the one running as PID 1 now switches PID 1 to it with `zpctl upgrade`: zpinit stays PID 1 and no service is restarted, so a node follows `zpinit::version` without a container restart. Before, the new binary only took effect on the next container start. Both the running and the target version have to be 0.11.0 or newer; otherwise the old behavior applies, so a node on 0.10.x still needs one restart to get there. The upgrade runs after the run's config changes are applied (zpinit refuses it while a service file on disk is not the running config) and waits up to a minute for services that are still starting. A refused upgrade fails the run with zpinit's reason, changes nothing and is retried on the next run. `zpinit::upgrade: false` turns it off and keeps PID 1 as it is until the container restarts.
- **`zpinit::checksums_sha256` pins the release a download is accepted from.** Downloads were, and still are, checked against the release's `checksums.txt`, but that file is fetched from the same place as the binary: it catches a broken download, not a tampered release or mirror. The new parameter takes the SHA-256 of that `checksums.txt` (one value for both binaries and both architectures), set by you next to `zpinit::version`. A download whose `checksums.txt` has another hash is rejected before the binary is fetched, and the run fails with nothing installed. It has to be changed together with the version and cannot be combined with `'latest'`. Unset, nothing changes.

### Bug Fixes

- **The `zpinit_version` fact survives a rolled-back upgrade.** When a new binary cannot take over, zpinit hands PID 1 back to the previous one, which then runs under a process name that is a number instead of `zpinit`. The fact only looked at that name, came back empty, and the class would have treated the node as having no zpinit at all and taken its log settings out of the config. PID 1 is now also recognized by the file it runs.

## v0.7.0

### Features

- **Per-service log files, rotation and supervisord log paths (zpinit >= 0.10.0).** The new `zpinit::log` hash is written as the `[log]` table of `zpinit.toml`: `dir` gives every service `<dir>/<name>.log` and `<dir>/<name>.err.log` instead of the container's stdout/stderr, and `max_size`, `max_age`, `backups` and `compress` set the rotation defaults. `zpinit::globals` carries any other top-level `zpinit.toml` key; setting either makes Puppet own that file. `zpinit::log_link_stdout` / `zpinit::log_link_stderr` create symlinks from a previous supervisor's paths (e.g. `/var/log/supervisor/program_%s.log`) to those default files, so scripts and log shippers that read the old paths keep working.
- **Log settings are taken over from `supervisord::programs` data.** `stdout_logfile_maxbytes` / `stdout_logfile_backups` (and the stderr variants) now map to `[log].max_size` / `[log].backups` instead of being ignored, `redirect_stderr` uses zpinit's `stderr = "stdout"`, and a relative `stdout_logfile` is resolved against `zpinit::supervisord_log_path` the way supervisord did. With `zpinit::supervisord_programs_key` set, a `zpinit::service` declared without any log parameter reads them from the hiera entry of the same name, for setups where the layer that turns `supervisord::program` into `zpinit::service` does not pass them on.
- **New `zpinit_version` fact and a version guard.** The fact reports the zpinit running as PID 1 (not the binary on disk). All of the above is held back with a warning below 0.10.0, because an older daemon rejects the new keys and a rejected `zpinit.toml` fails every reload and the next container start. Rolling these settings out restarts each service that gets a new log destination, once.

## v0.5.0

### Features

- **Install and update the `zpinit` and `zpctl` binaries from GitHub releases via the new `zpinit::version` parameter.** Set `zpinit::version` to a concrete version (e.g. `'0.5.1'`, a leading `v` is accepted) or the literal `'latest'`, and the `zpinit` class pulls in `zpinit::install`, which compares each binary's `--version` (the binaries print `v<version>`) against the target and, only on mismatch or absence, downloads the release asset for the node's architecture (`*-linux-amd64`/`*-linux-arm64`, mapped from the `os.architecture` fact), verifies it against the release `checksums.txt`, and installs it atomically (download to a temp file in `bin_dir`, then `mv` into place) so a partial or tampered download never replaces the live binary. A concrete version is checked with no network access; `'latest'` is resolved on each run via the `releases/latest` redirect (a single HEAD request, no token, not the rate-limited JSON API) and auto-upgrades the node when a new release lands. Left `undef` (the default) the class declares nothing, so binaries baked into the image are untouched and existing nodes are unaffected. A `manage_package` boolean (default `true`) acts as a master switch: set it `false` to keep Puppet's hands off the binaries on a specific node even when a broader hiera layer sets `version`. `bin_dir` (default `/usr/local/bin`) and `download_base_url` (override for an internal mirror) are also exposed on the `zpinit` class. Requires `curl` and `sha256sum` on the node. Updating the on-disk `zpinit` binary takes effect on the next container start (PID 1 is not hot-swapped); `zpctl` updates take effect immediately.

## v0.4.3

### Fixed

- **Never emit empty-string scalars (e.g. `replicas = ""`) in the TOML.** `replicas`/`cwd` are derived with `pick_default()`, which returns `''` (not `undef`) when all its arguments are unset. The dedup filter only dropped `undef`, so a service without `replicas`/`numprocs` rendered `replicas = ""`, which zpinit's TOML loader rejects (`unknown string "" (only "auto" allowed)`) — and one bad file fails `zpctl update`/`reread` for the whole services directory. The filter now drops empty strings as well as `undef`.

## v0.4.2

### Fixed

- **`start` loads a freshly written service file before failing.** On first deploy a just-written `.toml` is enabled, so `enabled?` is true and the `enable`/`zpctl update` path is skipped — but zpinit has not yet loaded the file into its running set, so `zpctl start` returned `unknown service` and the run failed. `start` now detects that case (unknown service, but the file exists per `resolve`), runs a scoped `zpctl update` to load it, and retries once. Without this, every zpinit-managed service failed to come up on its first Puppet run.

## v0.4.1

### Fixed

- **Accept loose supervisord parameter forms so real `supervisord::programs` data validates.** `supervisord::program` was untyped, so hiera carries booleans both as real booleans (`true`/`yes`) and as quoted strings (`'true'`/`'false'`). `zpinit::service` now types `autostart`/`autorestart` as `Variant[Boolean, String[1]]` and coerces them with `str2bool` (autorestart still honours `'unexpected'`). `priority` widened from `Integer[0, 999]` to `Integer[0, 9999]` (real data uses `1000`), and the filename prefix is now zero-padded to 4 digits (`0050_<name>.toml`) so priorities ≥ 1000 still sort correctly by filename.

## v0.4.0

### Changed

- **`zpinit::service` no longer declares a `Service` resource by default.** The conflated `ensure_process` parameter is replaced by a boolean `manage_service` (default `false`) plus `service_ensure` (`running`/`stopped`, default `running`). By default the define now manages **only** the `services/*.toml` file; set `manage_service => true` to also declare `service { <name>: provider => zpinit }` and wire `File ~> Service`. This prevents duplicate-declaration errors when an upstream module (apache, zabbix, nginx, ...) already owns `Service[X]` — that existing service is flipped to `provider => zpinit` separately, and `zpinit::service` just supplies the TOML. Removal is expressed with `ensure => absent`. `ensure_process` is still accepted (and ignored) so existing `supervisord::programs` data routes through `zpinit::service` without error. Breaking for anyone relying on the old auto-declared service; the module was not yet rolled out, so there are no affected consumers.

## v0.3.0

### Features

- **Data in modules: layered `zpinit::services` now merges across the whole hiera hierarchy.** The module ships its own `hiera.yaml` (v5) and `data/common.yaml` declaring `lookup_options` with `merge: hash` for `zpinit::services`. This makes service definitions spread across hiera layers (per-node, role, common, ...) merge instead of the default `first` (highest layer wins, the rest silently dropped), reproducing the old `hiera_hash('supervisord::programs', {})` behavior. The module's data is consulted as the lowest-priority layer automatically, so no change to the Puppet server's `hiera.yaml` is required; operators can override the key's merge to `deep` in their own data. The old `ensure_resources('supervisord::program', hiera_hash(...))` glue in `site.pp` collapses to `include zpinit`.

## v0.2.0

### Features

- **`zpinit::service` defined type.** Writes the service's `services/NNN_<name>.toml` *and* declares the matching `service { ...: provider => zpinit }`, wiring `File ~> Service` so config edits trigger a reload. Parameters mirror `supervisord::program` (accepted and mapped onto zpinit's schema; unmappable supervisord keys are accepted-and-ignored), with zpinit-native extras (`restart`, the `backoff_*` family, `replicas`, `reload_*`, `ready`, `extra_config`). The `ensure_process` enum (`running`/`stopped`/`removed`/`unmanaged`) controls the file/service wiring.
- **`zpinit` class** holds module defaults (`services_dir`, `config_file_mode`, `purge`) and turns a `zpinit::services` hash into `zpinit::service` resources, the data-driven equivalent of supervisord's `programs`.
- **`zpinit::to_toml` and `zpinit::command_array` functions** render the TOML and shell-word-split a String `command` into argv.

## v0.1.0

### Features

- **Initial `zpinit` service provider.** Drives runtime state (`status`/`start`/`stop`/`restart`) and boot-time enablement (the `.disabled` filename convention) via the `zpctl` control client, using `zpctl status --json`, `resolve`, scoped `update NAME`, `start --wait`, and the stable exit-code taxonomy. Requires zpinit >= 0.5.0. Does not write TOML files: those are managed separately (a `file` resource or baked into the image).
