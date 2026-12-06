#!/usr/bin/env bash
# Download and verify the Kali arm64 base image, then convert it to qcow2.
#
#   bin/fetch-kali.sh            # cloud image (default, unattended setup via cloud-init)
#   bin/fetch-kali.sh --installer  # netinst ISO, GPG-signed checksums (manual install)
#
# Cloud image: Kali publishes SHA256SUMS for cloud images WITHOUT a GPG signature.
# We check the SHA256 over HTTPS and say so loudly. The installer ISO is verified
# against the signed SHA256SUMS (Kali archive signing key).
set -euo pipefail
. "$(dirname "$0")/lib.sh"
cc_load_config
need curl shasum tar qemu-img

KALI_KEY_FPR="827C8569F2518CC677FECA1AED65462EC8D5E4C5" # public key fingerprint, not a secret  gitleaks:allow
MODE="cloud"
[ "${1:-}" = "--installer" ] && MODE="installer"

mkdir -p "$KALI_DIR"
cd "$KALI_DIR"

if [ "$MODE" = "cloud" ]; then
  BASE="https://kali.download/cloud-images/kali-$KALI_RELEASE"
  FILE="kali-linux-$KALI_RELEASE-cloud-genericcloud-arm64.tar.xz"
  OUT="kali-base-arm64.qcow2"
  if [ -f "$OUT" ]; then ok "$OUT already present, nothing to do"; exit 0; fi

  info "fetching SHA256SUMS"
  curl -fsSLO "$BASE/SHA256SUMS"
  if [ ! -f "$FILE" ]; then
    info "downloading $FILE"
    curl -fL --progress-bar -o "$FILE.part" "$BASE/$FILE"
    mv "$FILE.part" "$FILE"
  fi
  info "verifying SHA256"
  awk -v f="$FILE" '$2 == f' SHA256SUMS | shasum -a 256 -c - || die "checksum mismatch, refusing to continue"
  warn "Kali does not sign the cloud-image SHA256SUMS: integrity is checked, authenticity only via HTTPS."

  info "extracting and converting to qcow2 (only used blocks are stored)"
  tmp="$(mktemp -d "$KALI_DIR/extract.XXXXXX")"
  trap 'rm -rf "$tmp"' EXIT
  tar -xJf "$FILE" -C "$tmp" disk.raw
  qemu-img convert -f raw -O qcow2 "$tmp/disk.raw" "$OUT.part"
  mv "$OUT.part" "$OUT"
  ok "base image ready: $KALI_DIR/$OUT ($(du -h "$OUT" | cut -f1) on disk)"
else
  need gpg
  BASE="https://cdimage.kali.org/kali-$KALI_RELEASE"
  FILE="kali-linux-$KALI_RELEASE-installer-netinst-arm64.iso"
  curl -fsSLO "$BASE/SHA256SUMS"
  curl -fsSLO "$BASE/SHA256SUMS.gpg"
  GNUPGHOME="$(mktemp -d)"; export GNUPGHOME
  trap 'rm -rf "$GNUPGHOME"' EXIT
  curl -fsSL https://archive.kali.org/archive-key.asc | gpg --quiet --import
  gpg --with-colons --fingerprint "$KALI_KEY_FPR" | grep -q "fpr:::::::::$KALI_KEY_FPR:" \
    || die "Kali signing key fingerprint mismatch"
  # Accept only a good signature made by the pinned key: VALIDSIG's last field is
  # the primary key fingerprint. Any other imported key must not count.
  gpg --status-fd 1 --verify SHA256SUMS.gpg SHA256SUMS 2>/dev/null \
    | awk -v fpr="$KALI_KEY_FPR" '$2 == "VALIDSIG" && $NF == fpr {found=1} END {exit !found}' \
    || die "GPG signature check FAILED (no valid signature by $KALI_KEY_FPR)"
  ok "SHA256SUMS signed by the Kali archive key $KALI_KEY_FPR"
  [ -f "$FILE" ] || curl -fL --progress-bar -o "$FILE" "$BASE/$FILE"
  awk -v f="$FILE" '$2 == f' SHA256SUMS | shasum -a 256 -c - || die "checksum mismatch"
  ok "installer verified: $KALI_DIR/$FILE (see docs/utm-setup.md, manual install path)"
fi
