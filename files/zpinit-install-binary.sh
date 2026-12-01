#!/bin/sh
# Download, checksum-verify, and atomically install a single zpinit release
# binary. Managed by the zpinit Puppet module (zpinit::install); not meant to be
# run by hand. The calling exec's `unless` already gates on the installed
# version, so install mode unconditionally (re)downloads when invoked.
#
# Three modes:
#   zpinit-install-binary.sh --resolve <version> <base_url>
#       Print the version string the binaries report (`v<semver>`). `latest` is
#       resolved via the GitHub `releases/latest` redirect (one HEAD request, no
#       API token, not the rate-limited API); a concrete version prints as-is
#       with no network access. Used by the exec's `unless` check.
#
#   zpinit-install-binary.sh --upgrade <zpinit_path> <zpctl_path>
#       Switch the zpinit running as PID 1 to the binary at <zpinit_path> with
#       `zpctl upgrade` (in place: no service is restarted). Retries only while
#       zpinit answers "not possible right now" (a reload or a service boot is
#       still in flight); every other refusal fails at once with zpinit's
#       message.
#
#   zpinit-install-binary.sh <name> <version> <arch> <bin_dir> <base_url> [<sums_sha256>]
#       Resolve <version>, then download/verify/install <name> for <arch>.
#   name      zpinit | zpctl
#   version   bare semver (e.g. 0.5.1, leading v ok) or the literal `latest`
#   arch      release arch token: amd64 | arm64
#   bin_dir   install directory, e.g. /usr/local/bin
#   base_url  release download base (no trailing slash), .../releases/download
#   sums_sha256  optional SHA-256 the release's checksums.txt must have. The
#             binary is checked against checksums.txt either way, but that
#             file comes from the same place as the binary; this value comes
#             from the operator, so a tampered release or mirror cannot
#             supply a matching one.
set -eu

# resolve_version <version-or-latest> <base_url> -> prints bare semver (no `v`).
# Only `latest` touches the network.
resolve_version() {
  _v="$1"
  _base="$2"
  case "$_v" in
    latest)
      # .../releases/download -> .../releases/latest, which 302-redirects to
      # .../releases/tag/v<semver>. Read the redirect target, no body fetched.
      _lurl="$(printf '%s' "$_base" | sed -E 's#/download/?$#/latest#')"
      _redir="$(curl -fsS -o /dev/null -w '%{redirect_url}' -I "$_lurl")"
      _tag="$(printf '%s' "$_redir" | sed -n -E 's#.*/tag/(v?[0-9][^/]*)$#\1#p')"
      [ -n "$_tag" ] || {
        echo "zpinit-install: could not resolve 'latest' from ${_lurl} (redirect: ${_redir:-none})" >&2
        return 1
      }
      printf '%s' "${_tag#v}"
      ;;
    *)
      printf '%s' "${_v#v}"
      ;;
  esac
}

if [ "${1:-}" = "--resolve" ]; then
  printf 'v%s\n' "$(resolve_version "$2" "$3")"
  exit 0
fi

if [ "${1:-}" = "--upgrade" ]; then
  zpinit_path="$2"
  zpctl_path="$3"
  # Up to a minute: a `zpctl update` earlier in the same Puppet run may have
  # left services booting, and zpinit turns an upgrade down until they are up.
  attempts=12
  while :; do
    if out="$("$zpctl_path" upgrade "$zpinit_path" 2>&1)"; then
      printf '%s\n' "$out"
      exit 0
    fi
    attempts=$((attempts - 1))
    case "$out" in
      *'not possible right now'*)
        if [ "$attempts" -gt 0 ]; then
          sleep 5
          continue
        fi
        ;;
    esac
    printf '%s\n' "$out" >&2
    exit 1
  done
fi

name="$1"
version="$2"
arch="$3"
bin_dir="$4"
base_url="$5"
sums_sha256="${6:-}"

ver="$(resolve_version "$version" "$base_url")"
asset="${name}-linux-${arch}"
url="${base_url}/v${ver}/${asset}"
sums_url="${base_url}/v${ver}/checksums.txt"

# mktemp inside bin_dir so the final `mv` is an atomic same-filesystem rename
# (a half-written download never appears as the live binary).
tmp="$(mktemp "${bin_dir}/.${name}.XXXXXX")"
sums="$(mktemp)"
cleanup() { rm -f "$tmp" "$sums"; }
trap cleanup EXIT INT TERM

curl -fsSL -o "$sums" "$sums_url"

# The pinned value is checked before anything from checksums.txt is believed,
# and before the binary is fetched at all.
if [ -n "$sums_sha256" ]; then
  sums_actual="$(sha256sum "$sums" | awk '{ print $1 }')"
  [ "$sums_actual" = "$sums_sha256" ] || {
    echo "zpinit-install: ${sums_url} does not match the pinned checksum (zpinit::checksums_sha256): expected ${sums_sha256}, got ${sums_actual}" >&2
    exit 1
  }
fi

curl -fsSL -o "$tmp" "$url"

expected="$(awk -v a="$asset" '$2 == a { print $1 }' "$sums")"
[ -n "$expected" ] || { echo "zpinit-install: no checksum for ${asset} in ${sums_url}" >&2; exit 1; }

actual="$(sha256sum "$tmp" | awk '{ print $1 }')"
[ "$expected" = "$actual" ] || {
  echo "zpinit-install: checksum mismatch for ${asset}: expected ${expected}, got ${actual}" >&2
  exit 1
}

chmod 0755 "$tmp"
mv -f "$tmp" "${bin_dir}/${name}"
trap - EXIT INT TERM
rm -f "$sums"
echo "zpinit-install: installed ${name} v${ver} to ${bin_dir}/${name}"
