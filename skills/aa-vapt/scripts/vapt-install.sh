#!/usr/bin/env bash
# vapt-install.sh — install the Trivy scanner from its GitHub release, checksum verified.
#
# Usage: vapt-install.sh [--dir DIR] [--version X.Y.Z] [--force] [--dry-run]
#   --dir DIR        install directory (default ~/.local/bin)
#   --version V      Trivy version (default: latest release, from the releases/latest redirect)
#   --force          reinstall even when trivy is already on PATH
#   --dry-run        print the URLs and exit
# Verifies the tarball against trivy_<v>_checksums.txt (sha256). When cosign is installed it also
# verifies the keyless signature of the tarball (.sig/.pem assets) if they exist.
# Mirror: AA_TRIVY_RELEASES (default https://github.com/aquasecurity/trivy/releases).
# Other ways: brew install trivy | apt/rpm repositories | docker run aquasec/trivy.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
. "$HERE/../lib/vapt.sh"

dir="$HOME/.local/bin"; ver=""; force=false; dry=false
while (($#)); do
  case "$1" in
    --dir) dir="$2"; shift 2 ;;
    --version) ver="${2#v}"; shift 2 ;;
    --force) force=true; shift ;;
    --dry-run) dry=true; shift ;;
    -h|--help) vapt_usage "$0"; exit 0 ;;
    *) aa_die "unknown option: $1" ;;
  esac
done
aa_need curl tar
if ! $force && ! $dry && command -v trivy >/dev/null 2>&1; then aa_ok "trivy already installed: $(trivy --version 2>/dev/null | head -n 1)"; exit 0; fi

case "$(uname -s)" in Linux) os=Linux ;; Darwin) os=macOS ;; FreeBSD) os=FreeBSD ;; *) aa_die "unsupported OS: $(uname -s)" ;; esac
case "$(uname -m)" in x86_64|amd64) arch=64bit ;; arm64|aarch64) arch=ARM64 ;; armv7l|armv6l) arch=ARM ;; i386|i686) arch=32bit ;; ppc64le) arch=PPC64LE ;; s390x) arch=s390x ;; *) aa_die "unsupported CPU: $(uname -m)" ;; esac

if [[ -z "$ver" ]]; then
  loc=$(curl -sSI -A "$VAPT_UA" --max-time 30 "$AA_TRIVY_RELEASES/latest" 2>/dev/null | tr -d '\r' | awk 'tolower($1) == "location:" { print $2 }' | tail -n 1)
  ver=$(printf '%s' "$loc" | sed -n 's#.*/tag/v\{0,1\}\([0-9][^/]*\)$#\1#p')
  [[ -n "$ver" ]] || aa_die "cannot find the latest Trivy release at $AA_TRIVY_RELEASES/latest (pass --version)"
fi
asset="trivy_${ver}_${os}-${arch}.tar.gz"
base="$AA_TRIVY_RELEASES/download/v$ver"
if $dry; then printf '%s/%s\n%s/trivy_%s_checksums.txt\n' "$base" "$asset" "$base" "$ver"; exit 0; fi

aa_tmpdir tmp
aa_info "downloading $base/$asset"
curl -sSfL -A "$VAPT_UA" --max-time 300 -o "$tmp/$asset" "$base/$asset" || aa_die "download failed: $base/$asset"
if curl -sSfL -A "$VAPT_UA" --max-time 60 -o "$tmp/checksums.txt" "$base/trivy_${ver}_checksums.txt" 2>/dev/null; then
  want=$(awk -v a="$asset" '$2 == a || $2 == "*" a { print $1 }' "$tmp/checksums.txt")
  got=$(vapt_file_sha256 "$tmp/$asset")
  [[ -n "$want" ]] || aa_die "checksums file has no entry for $asset"
  [[ "$want" == "$got" ]] || aa_die "checksum mismatch for $asset: expected $want, got $got"
  aa_ok "sha256 verified: $got"
else
  aa_warn "no checksums file at $base; checksum not verified"
fi
if command -v cosign >/dev/null 2>&1 \
  && curl -sSfL -o "$tmp/a.sig" "$base/$asset.sig" 2>/dev/null && curl -sSfL -o "$tmp/a.pem" "$base/$asset.pem" 2>/dev/null; then
  cosign verify-blob --certificate "$tmp/a.pem" --signature "$tmp/a.sig" \
    --certificate-identity-regexp 'https://github\.com/aquasecurity/trivy/' \
    --certificate-oidc-issuer https://token.actions.githubusercontent.com "$tmp/$asset" >/dev/null 2>&1 \
    && aa_ok "cosign signature verified" || aa_die "cosign signature verification failed"
fi
tar -xzf "$tmp/$asset" -C "$tmp" trivy || aa_die "tarball has no trivy binary"
mkdir -p "$dir"
cp "$tmp/trivy" "$dir/trivy"; chmod +x "$dir/trivy"
aa_ok "installed $dir/trivy"
"$dir/trivy" --version 2>/dev/null | head -n 1 || true
case ":$PATH:" in *":$dir:"*) ;; *) aa_warn "$dir is not on PATH" ;; esac
