#!/usr/bin/env bash
# Build the LiteDesk OS live ISO (Debian 12 "Bookworm", 64-bit).
# Run as root on Debian Bookworm. The GitHub workflow does this in a container.
set -Eeuo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="$REPO_DIR/work"
OUT_DIR="$REPO_DIR/output"
ISO_NAME="litedesk-os-bookworm-amd64.iso"

die() { echo "ERROR: $*" >&2; exit 1; }

(( EUID == 0 )) || die "run as root: sudo ./build.sh"
command -v lb >/dev/null || die "live-build is not installed: apt-get install live-build"
grep -q '^VERSION_CODENAME=bookworm' /etc/os-release || die "this script must run on Debian Bookworm"
for file in packages.list install.sh setup-apps.sh; do
    [[ -f "$REPO_DIR/$file" ]] || die "missing $file next to build.sh"
done

# Start clean. "lb clean" also releases mounts left by an interrupted build.
if [[ -d "$WORK_DIR" ]]; then
    (cd "$WORK_DIR" && lb clean --purge) || true
    rm -rf --one-file-system "$WORK_DIR"
fi
mkdir -p "$WORK_DIR" "$OUT_DIR"
cd "$WORK_DIR"

lb config \
    --distribution bookworm \
    --architecture amd64 \
    --linux-flavours amd64 \
    --archive-areas "main contrib non-free non-free-firmware" \
    --binary-image iso-hybrid \
    --bootloaders "syslinux,grub-efi" \
    --debian-installer none \
    --apt-recommends false \
    --apt-indices false \
    --firmware-binary false \
    --firmware-chroot false \
    --memtest none \
    --chroot-squashfs-compression-type zstd \
    --image-name litedesk \
    --iso-application "LiteDesk OS" \
    --iso-volume "LITEDESK" \
    --bootappend-live "boot=live components quiet username=user hostname=litedesk locales=en_US.UTF-8"

cp "$REPO_DIR/packages.list" config/package-lists/litedesk.list.chroot

# ---- Files copied into the operating system ---------------------------------
INCLUDES=config/includes.chroot_after_packages

install -D -m 0755 "$REPO_DIR/install.sh"    "$INCLUDES/usr/local/bin/litedesk-install"
install -D -m 0755 "$REPO_DIR/setup-apps.sh" "$INCLUDES/usr/local/bin/litedesk-setup"

# Write standard input to a file inside the image.
add_file() {
    mkdir -p "$(dirname "$INCLUDES/$1")"
    cat > "$INCLUDES/$1"
}

# Compressed swap in RAM: the main reason a 1 GB machine stays responsive.
add_file etc/default/zramswap <<'EOF'
ALGO=zstd
PERCENT=60
PRIORITY=100
EOF

add_file etc/sysctl.d/99-litedesk-lowram.conf <<'EOF'
vm.swappiness=100
vm.page-cluster=0
EOF

add_file etc/systemd/journald.conf.d/50-litedesk.conf <<'EOF'
[Journal]
SystemMaxUse=50M
RuntimeMaxUse=16M
EOF

# Debian's chromium launcher reads extra flags from /etc/chromium.d/
add_file etc/chromium.d/litedesk-lowram <<'EOF'
export CHROMIUM_FLAGS="$CHROMIUM_FLAGS --process-per-site --disk-cache-size=52428800"
EOF

# ---- Commands run inside the image after packages are installed -------------
mkdir -p config/hooks/normal
cat > config/hooks/normal/0500-litedesk.hook.chroot <<'EOF'
#!/bin/sh
set -e

sed -i 's/^# *\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
locale-gen
update-locale LANG=en_US.UTF-8

/usr/local/bin/litedesk-setup theme
/usr/local/bin/litedesk-setup flathub
/usr/local/bin/litedesk-install --install-shortcut

# Background maintenance jobs that cause memory spikes on small machines
systemctl mask man-db.timer e2scrub_all.timer
EOF
chmod +x config/hooks/normal/0500-litedesk.hook.chroot

# ---- Build ------------------------------------------------------------------
lb build 2>&1 | tee "$OUT_DIR/build.log"

shopt -s nullglob
isos=(*.iso)
(( ${#isos[@]} > 0 )) || die "no ISO was produced, see output/build.log"

mv "${isos[0]}" "$OUT_DIR/$ISO_NAME"
cd "$OUT_DIR"
sha256sum "$ISO_NAME" > "$ISO_NAME.sha256"
echo "Done: $OUT_DIR/$ISO_NAME"
ls -lh "$OUT_DIR"
