# @summary Tab completion for `zpctl` in interactive bash shells.
#
# Private class, declared by the `zpinit` class unless `$zpinit::completion` is
# false. It keeps the script that `zpctl completion bash` prints in a file and
# makes interactive bash shells load it, so `zpctl rest<Tab>` and
# `zpctl stop <Tab>` (service names, asked from the running zpinit) work for
# anyone who logs in or runs `docker exec -it ... bash`.
#
# The script comes from the installed `zpctl`, not from this module: it is
# glue around `zpctl __complete`, and the two have to match. It is written
# again whenever a new `zpctl` prints a different one. A `zpctl` older than
# 0.12.0 has no `completion` command; the node is then left without the script
# (no failure) and gets it on the first run after `zpctl` was updated.
#
# Loading is a line in the system-wide bashrc, because a `docker exec` shell is
# not a login shell and never reads `/etc/profile.d`. The bash-completion
# package is not needed.
#
# @api private
#
# @param bin_dir
#   Directory searched first for `zpctl`; the usual system directories follow.
class zpinit::completion (
  Stdlib::Absolutepath $bin_dir = '/usr/local/bin',
) {
  assert_private()

  # Alpine's bash sources every /etc/bash/*.sh from interactive shells, so the
  # script goes there and no bashrc line is needed. Debian/Ubuntu and the
  # RedHat family have one system-wide bashrc each.
  if $facts['os']['name'] == 'Alpine' {
    $_script = '/etc/bash/zpctl-completion.sh'
    $_bashrc = undef
  } else {
    $_script = '/etc/zpctl-completion.bash'
    $_bashrc = $facts['os']['family'] ? {
      'RedHat' => '/etc/bashrc',
      default  => '/etc/bash.bashrc',
    }
  }

  # `onlyif` is what keeps a node with an older zpctl quiet: there `completion`
  # is not a local command, zpctl exits non-zero and nothing is written. The
  # script is replaced by rename so a shell that starts meanwhile never
  # sources half a file.
  #
  # root's shells source this file, so it must never be writable by anyone
  # else. An exec inherits the umask of whatever started Puppet (0 in some
  # containers, which made the file 0666): the umask is set here for the
  # write, and the File below corrects a script that is already there. That
  # File has no `ensure` on purpose, so it never creates an empty script on a
  # node whose zpctl cannot print one.
  exec { 'zpctl-completion':
    command  => "zpctl completion bash > ${_script}.tmp && mv -f ${_script}.tmp ${_script}",
    onlyif   => "[ -d ${dirname($_script)} ] && zpctl completion bash >/dev/null 2>&1",
    unless   => "[ \"\$(zpctl completion bash 2>/dev/null)\" = \"\$(cat ${_script} 2>/dev/null)\" ]",
    path     => [$bin_dir, '/usr/local/sbin', '/usr/local/bin', '/usr/sbin', '/usr/bin', '/sbin', '/bin'],
    provider => shell,
    umask    => '0022',
  }
  -> file { $_script:
    owner => 'root',
    group => 'root',
    mode  => '0644',
  }

  if $_bashrc {
    # Guarded, so the line is harmless on a node that has no script yet.
    file_line { 'zpctl-completion':
      path => $_bashrc,
      line => "if [ -r ${_script} ]; then . ${_script}; fi",
    }
  }
}
