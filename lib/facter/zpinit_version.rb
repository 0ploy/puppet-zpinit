# zpinit_version: version of the zpinit that is RUNNING as PID 1, e.g. "0.10.0".
# Unset when PID 1 is not zpinit.
#
# Read from /proc/1/exe, not from the binary on PATH: zpinit::install replaces
# the on-disk binary first and PID 1 only follows once `zpctl upgrade` has
# switched it (or the container restarted), and it is the running daemon that
# has to parse the config Puppet writes. The class uses this to hold back
# config keys an older daemon would reject, and to decide whether the running
# zpinit can be upgraded in place.
#
# PID 1 counts as zpinit by its process name or by the file it runs. The name
# alone is not enough: after a `zpctl upgrade` that was rolled back, the
# previous binary runs from an inherited descriptor and its process name is
# that descriptor's number. Its /proc/1/exe link still names the zpinit file
# (with " (deleted)" appended once the file was replaced on disk).
Facter.add(:zpinit_version) do
  confine kernel: 'Linux'
  setcode do
    begin
      exe = File.readlink('/proc/1/exe').sub(/ \(deleted\)\z/, '')
      if File.read('/proc/1/comm').strip == 'zpinit' || File.basename(exe) == 'zpinit'
        out = Facter::Core::Execution.execute('/proc/1/exe --version', on_fail: nil)
        match = out && out.match(/(\d+\.\d+\.\d+)/)
        match && match[1]
      end
    rescue StandardError
      nil
    end
  end
end
