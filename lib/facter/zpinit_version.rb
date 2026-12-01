# zpinit_version: version of the zpinit that is RUNNING as PID 1, e.g. "0.10.0".
# Unset when PID 1 is not zpinit.
#
# Read from /proc/1/exe, not from the binary on PATH: zpinit::install can
# replace the on-disk binary, but PID 1 is not hot-swapped, and it is the
# running daemon that has to parse the config Puppet writes. The class uses
# this to hold back config keys an older daemon would reject.
Facter.add(:zpinit_version) do
  confine kernel: 'Linux'
  setcode do
    begin
      if File.read('/proc/1/comm').strip == 'zpinit'
        out = Facter::Core::Execution.execute('/proc/1/exe --version', on_fail: nil)
        match = out && out.match(/(\d+\.\d+\.\d+)/)
        match && match[1]
      end
    rescue StandardError
      nil
    end
  end
end
