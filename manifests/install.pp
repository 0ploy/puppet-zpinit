# @summary Install or update the `zpinit` and `zpctl` binaries from GitHub releases.
#
# Private class, declared by the `zpinit` class only when `$zpinit::version` is
# set. For each binary it compares the installed `--version` (the binaries print
# `v<version>`) against the target and, on mismatch or absence, downloads the
# pinned release asset for the node's architecture, verifies it against the
# release `checksums.txt`, and installs it atomically. With `$zpinit::version`
# unset this class is never declared, so a binary baked into the image is left
# untouched.
#
# Requires `curl` and `sha256sum` on the node (present on the supported base
# images). `zpctl` is a client, so its update takes effect immediately. A new
# `zpinit` binary on disk is not what runs as PID 1: with `$upgrade` the running
# zpinit is switched to it in place (`zpctl upgrade`), otherwise it takes effect
# when the container next starts.
#
# @api private
#
# @param version
#   Target version, e.g. `'0.5.1'` (a leading `v` is accepted), or the literal
#   `'latest'` to track the newest GitHub release. A concrete version is checked
#   with no network access; `'latest'` is resolved on each run via the
#   `releases/latest` redirect (one HEAD request, not the rate-limited API) and
#   auto-upgrades when a new release lands.
# @param bin_dir
#   Directory the binaries are installed into. Must be writable and on `PATH`.
# @param download_base_url
#   Release-download base URL without the tag. Override for an internal mirror;
#   the asset and `checksums.txt` are fetched from `<base>/v<version>/`.
# @param upgrade
#   Switch the zpinit running as PID 1 to the installed binary with `zpctl
#   upgrade` whenever the two differ. The `zpinit` class only passes true when
#   both the running and the target version have the feature (>= 0.11.0).
# @param checksums_sha256
#   SHA-256 the release's `checksums.txt` must have, or the download is
#   rejected. See the `zpinit` class.
class zpinit::install (
  String[1]                              $version,
  Stdlib::Absolutepath                   $bin_dir           = '/usr/local/bin',
  String[1]                              $download_base_url = 'https://github.com/0ploy/zpinit/releases/download',
  Boolean                                $upgrade           = false,
  Optional[Pattern[/\A[0-9a-f]{64}\z/]]  $checksums_sha256  = undef,
) {
  assert_private()

  # A pinned checksum belongs to one release; `latest` moves on without it.
  if $checksums_sha256 and $version == 'latest' {
    fail("zpinit::install: checksums_sha256 pins one release and cannot be combined with version => 'latest'; set a concrete version")
  }

  # Release assets are named *-linux-<goarch>. Map the node's architecture fact
  # (Debian/Ubuntu: amd64/arm64; RedHat: x86_64/aarch64) onto Go's arch names.
  $_arch = $facts['os']['architecture'] ? {
    'x86_64'  => 'amd64',
    'amd64'   => 'amd64',
    'aarch64' => 'arm64',
    'arm64'   => 'arm64',
    default   => fail("zpinit::install: unsupported architecture '${facts['os']['architecture']}'"),
  }

  # Helper does download + checksum-verify + atomic install; idempotency is the
  # exec's `unless` version check, so the helper itself always (re)downloads.
  $_helper = "${bin_dir}/.zpinit-install-binary"
  file { $_helper:
    ensure => file,
    owner  => 'root',
    group  => 'root',
    mode   => '0755',
    source => 'puppet:///modules/zpinit/zpinit-install-binary.sh',
  }

  ['zpinit', 'zpctl'].each |String $bin| {
    $_path = "${bin_dir}/${bin}"
    # The helper resolves `$version` (a concrete version with no network, or
    # `latest` via one redirect HEAD) to the `v<semver>` the binary reports, so
    # the check stays exact and `latest` auto-upgrades when a new release lands.
    exec { "zpinit-install-${bin}":
      command  => "${_helper} ${bin} '${version}' ${_arch} ${bin_dir} ${download_base_url} ${checksums_sha256}",
      unless   => "${_path} --version 2>/dev/null | grep -Fxq \"\$(${_helper} --resolve '${version}' ${download_base_url})\"",
      path     => ['/usr/local/sbin', '/usr/local/bin', '/usr/sbin', '/usr/bin', '/sbin', '/bin'],
      provider => shell,
      require  => File[$_helper],
    }
  }

  if $upgrade {
    # The binary on disk is not the one running as PID 1 until zpinit is told
    # to switch. `zpctl upgrade` does that in place: same PID 1, every service
    # keeps running. The check compares the two files and not their versions,
    # so it also retries an upgrade that an earlier run was refused, and it
    # passes the path explicitly because PID 1 may have been started from
    # another one.
    #
    # It runs AFTER the run's config changes were applied (zpinit::reload here,
    # the Service of a zpinit::service there): zpinit refuses to upgrade while
    # the files on disk differ from what is running. Never turn that around
    # into "upgrade before the config": a refused upgrade would then fail every
    # service's config as a dependency, including the change that unblocks it.
    include zpinit::reload
    exec { 'zpinit-upgrade':
      command   => "${_helper} --upgrade ${bin_dir}/zpinit ${bin_dir}/zpctl",
      unless    => "a=\"\$(sha256sum < /proc/1/exe)\" && b=\"\$(sha256sum < ${bin_dir}/zpinit)\" && [ \"\$a\" = \"\$b\" ]",
      path      => ['/usr/local/sbin', '/usr/local/bin', '/usr/sbin', '/usr/bin', '/sbin', '/bin'],
      provider  => shell,
      logoutput => true,
      require   => [
        File[$_helper],
        Exec['zpinit-install-zpinit'],
        Exec['zpinit-install-zpctl'],
        Class['zpinit::reload'],
      ],
    }
  }
}
