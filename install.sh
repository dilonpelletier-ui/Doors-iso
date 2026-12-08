#!/usr/bin/env bash
# LiteDesk OS graphical installer. Runs from the live USB/CD.
#   install.sh                      start the wizard
#   install.sh --install-shortcut   add the menu and desktop shortcut (build time)
set -Eeuo pipefail

TITLE="LiteDesk OS Setup"
LIVE_MEDIUM=/run/live/medium
SQUASHFS="$LIVE_MEDIUM/live/filesystem.squashfs"
SOURCE=/mnt/litedesk-source
TARGET=/mnt/litedesk-target
LOG=/var/log/litedesk-install.log
LOCK=/run/litedesk-install.lock
EFI_DIR=/sys/firmware/efi
MIN_BYTES=$((20 * 1000 * 1000 * 1000))

MODE="" DISK="" ROOT_PART="" ESP_PART="" PICKED=""
NEW_USER="" PASSWORD="" NEW_HOST="" TIMEZONE="" INSTALL_APPS=no

# ---- Desktop shortcut -------------------------------------------------------
if [[ ${1:-} == --install-shortcut ]]; then
    mkdir -p /usr/share/applications /etc/skel/Desktop
    cat > /usr/share/applications/litedesk-install.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Install LiteDesk OS
Comment=Install this system to a hard drive
Exec=/usr/local/bin/litedesk-install
Icon=system-software-install
Terminal=false
Categories=System;
EOF
    install -m 0755 /usr/share/applications/litedesk-install.desktop \
        /etc/skel/Desktop/litedesk-install.desktop
    exit 0
fi

# ---- Become root (the live user has password-free sudo) ---------------------
if (( EUID != 0 )); then
    if sudo -n true 2>/dev/null; then
        exec sudo -n env DISPLAY="${DISPLAY:-:0}" \
            XAUTHORITY="${XAUTHORITY:-$HOME/.Xauthority}" \
            "$(readlink -f -- "$0")" "$@"
    fi
    zenity --error --title="$TITLE" --width=420 \
        --text="Setup needs administrator rights. Start it from the live session."
    exit 1
fi

# ---- Helpers ----------------------------------------------------------------
ui() { zenity --title="$TITLE" --width=520 "$@"; }
warn_box() { ui --error --text="$1" || true; }
fail() { warn_box "$1"; exit 1; }

part_path() {
    # /dev/sda + 1 = /dev/sda1, /dev/nvme0n1 + 1 = /dev/nvme0n1p1
    if [[ $1 =~ [0-9]$ ]]; then echo "${1}p$2"; else echo "$1$2"; fi
}

parent_disk() { echo "/dev/$(lsblk -dno PKNAME "$1")"; }

live_disk() {
    local source parent
    source="$(findmnt -no SOURCE "$LIVE_MEDIUM")" || return 0
    parent="$(lsblk -dno PKNAME "$source" 2>/dev/null || true)"
    if [[ -n $parent ]]; then echo "/dev/$parent"; else echo "$source"; fi
}

size_of() { lsblk -dno SIZE "$1" | tr -d ' '; }

big_enough() { (( $(blockdev --getsize64 "$1") >= MIN_BYTES )); }

# Unmount and swapoff everything that lives on a disk or partition.
release_device() {
    local dev
    while read -r dev; do
        swapoff "$dev" 2>/dev/null || true
        while findmnt -rn -S "$dev" >/dev/null 2>&1; do
            umount "$dev"
        done
    done < <(lsblk -pnlo NAME "$1")
}

# ---- Wizard pages -----------------------------------------------------------
choose_disk() {
    local dev type model live rows=()
    live="$(live_disk)"
    while read -r dev type; do
        [[ $type == disk ]] || continue
        case $dev in /dev/zram*|/dev/ram*|/dev/fd*) continue ;; esac
        [[ $dev == "$live" ]] && continue
        model="$(lsblk -dno MODEL "$dev" | sed 's/[[:space:]]*$//')"
        rows+=(FALSE "$dev" "$(size_of "$dev")" "${model:-Unknown drive}")
    done < <(lsblk -dpno NAME,TYPE)

    (( ${#rows[@]} > 0 )) || fail "No drive was found. In a virtual machine, add a virtual disk of 25 GB or more."

    DISK="$(ui --list --radiolist --height=320 \
        --text="Choose the drive to <b>ERASE</b>:" \
        --column="" --column="Drive" --column="Size" --column="Model" \
        --print-column=2 "${rows[@]}")" || exit 0
    [[ -n $DISK ]] || fail "No drive was selected."
    big_enough "$DISK" || fail "$DISK is too small. At least 20 GB is required."
}

choose_partition() {
    local dev type fs live rows=()
    live="$(live_disk)"
    while read -r dev type; do
        [[ $type == part ]] || continue
        [[ $dev == "$live" || "$(parent_disk "$dev")" == "$live" ]] && continue
        fs="$(lsblk -dno FSTYPE "$dev")"
        rows+=(FALSE "$dev" "$(size_of "$dev")" "${fs:-none}")
    done < <(lsblk -pnlo NAME,TYPE)

    (( ${#rows[@]} > 0 )) || fail "No partitions were found. Create them in GParted first."

    PICKED="$(ui --list --radiolist --height=360 --text="$1" \
        --column="" --column="Partition" --column="Size" --column="Filesystem" \
        --print-column=2 "${rows[@]}")" || exit 0
    [[ -n $PICKED ]] || fail "No partition was selected."
}

manual_partitioning() {
    ui --info --text="GParted will open now.\n\n• Create an <b>ext4</b> partition of 20 GB or more.\n• UEFI computers also need an EFI partition (FAT32 with the 'esp' flag).\n• BIOS computers with a GPT disk also need a 1 MB 'bios_grub' partition.\n\nApply your changes, then close GParted." || exit 0
    gparted >>"$LOG" 2>&1 || true
    partprobe >>"$LOG" 2>&1 || true
    udevadm settle

    choose_partition "Choose the partition for LiteDesk. <b>It will be formatted.</b>"
    ROOT_PART="$PICKED"
    big_enough "$ROOT_PART" || fail "$ROOT_PART is too small. At least 20 GB is required."
    DISK="$(parent_disk "$ROOT_PART")"

    if [[ $FIRMWARE == uefi ]]; then
        choose_partition "Choose the EFI partition. It will <b>not</b> be erased."
        ESP_PART="$PICKED"
        [[ $ESP_PART != "$ROOT_PART" ]] || fail "The EFI partition and the system partition must differ."
        [[ "$(blkid -s TYPE -o value "$ESP_PART" || true)" == vfat ]] || fail "$ESP_PART is not FAT32."
    elif [[ "$(lsblk -dno PTTYPE "$DISK")" == gpt ]]; then
        lsblk -pnlo PARTTYPE "$DISK" | grep -qi '21686148-6449-6e6f-744e-656564454649' \
            || fail "This GPT disk needs a 1 MB partition with the 'bios_grub' flag."
    fi
}

ask_account() {
    local again
    while true; do
        NEW_USER="$(ui --entry --text="Choose a username (lowercase letters, digits, - or _):")" || exit 0
        if [[ ! $NEW_USER =~ ^[a-z][a-z0-9_-]{0,31}$ ]]; then
            warn_box "That username is not valid. Start with a lowercase letter."
        elif [[ $NEW_USER != user ]] && { getent passwd "$NEW_USER" || getent group "$NEW_USER"; } >/dev/null; then
            warn_box "That name is reserved by the system. Choose another."
        else
            break
        fi
    done

    while true; do
        PASSWORD="$(ui --entry --hide-text --text="Password for $NEW_USER (at least 4 characters):")" || exit 0
        again="$(ui --entry --hide-text --text="Type the password again:")" || exit 0
        if (( ${#PASSWORD} < 4 )); then
            warn_box "The password is too short."
        elif [[ $PASSWORD != "$again" ]]; then
            warn_box "The passwords do not match."
        else
            break
        fi
    done

    while true; do
        NEW_HOST="$(ui --entry --text="Name this computer:" --entry-text="litedesk-pc")" || exit 0
        [[ $NEW_HOST =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]] && break
        warn_box "Use only letters, digits and hyphens."
    done
}

ask_options() {
    local zones
    mapfile -t zones < <({ echo UTC; awk '!/^#/ {print $3}' /usr/share/zoneinfo/zone1970.tab; } | sort -u)
    TIMEZONE="$(ui --list --height=480 --text="Choose your time zone:" \
        --column="Time zone" "${zones[@]}")" || exit 0
    TIMEZONE="${TIMEZONE:-UTC}"

    if ui --question --ok-label="Yes" --cancel-label="No" \
        --text="Install Discord and Sober (for Roblox) on first start?\n\nThis needs internet and downloads several GB. Both run poorly with 1 GB of RAM."; then
        INSTALL_APPS=yes
    fi
}

confirm() {
    local plan
    if [[ $MODE == erase ]]; then
        plan="<b>ALL DATA on $DISK ($(size_of "$DISK")) will be deleted.</b>"
    else
        plan="<b>$ROOT_PART will be formatted.</b> Boot loader disk: $DISK"
    fi
    ui --question --default-cancel --ok-label="Install" --cancel-label="Cancel" \
        --text="$plan\n\nUser: $NEW_USER\nComputer: $NEW_HOST\nTime zone: $TIMEZONE\nApps on first start: $INSTALL_APPS" || exit 0
}

# ---- Installation -----------------------------------------------------------
# Progress goes to zenity on file descriptor 3, everything else goes to the log.
step() {
    echo "== $2"
    printf '%s\n# %s\n' "$1" "$2" >&3 2>/dev/null || true
}

in_target() {
    chroot "$TARGET" /usr/bin/env LC_ALL=C DEBIAN_FRONTEND=noninteractive \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin "$@"
}

do_install() {
    exec 3>&1 >>"$LOG" 2>&1
    local dir kver pkg hook group groups=() live_pkgs=() kernels=()

    step 2 "Preparing the drive"
    if [[ $MODE == erase ]]; then
        release_device "$DISK"
        wipefs -af "$DISK"
        if [[ $FIRMWARE == uefi ]]; then
            parted -s "$DISK" mklabel gpt \
                mkpart ESP fat32 1MiB 513MiB set 1 esp on \
                mkpart root ext4 513MiB 100%
            ESP_PART="$(part_path "$DISK" 1)"
            ROOT_PART="$(part_path "$DISK" 2)"
        else
            parted -s "$DISK" mklabel msdos mkpart primary ext4 1MiB 100% set 1 boot on
            ROOT_PART="$(part_path "$DISK" 1)"
        fi
        partprobe "$DISK"
        udevadm settle
        if [[ -n $ESP_PART ]]; then mkfs.vfat -F 32 -n EFI "$ESP_PART"; fi
    else
        release_device "$ROOT_PART"
    fi

    step 8 "Formatting $ROOT_PART"
    mkfs.ext4 -F -L litedesk "$ROOT_PART"
    mkdir -p "$SOURCE" "$TARGET"
    mount "$ROOT_PART" "$TARGET"
    mount -t squashfs -o loop,ro "$SQUASHFS" "$SOURCE"

    step 12 "Copying the system (this takes a while)"
    rsync -aHAX --no-inc-recursive --info=progress2 "$SOURCE/" "$TARGET/" \
        | stdbuf -oL tr '\r' '\n' \
        | while read -r _ percent _; do
              [[ $percent =~ ^([0-9]+)%$ ]] || continue
              echo $((12 + BASH_REMATCH[1] * 63 / 100)) >&3 2>/dev/null || true
          done

    step 76 "Writing system settings"
    mkdir -p "$TARGET"/{boot,dev,proc,sys,run,tmp}
    chmod 1777 "$TARGET/tmp"
    if [[ -n $ESP_PART ]]; then
        mkdir -p "$TARGET/boot/efi"
        mount "$ESP_PART" "$TARGET/boot/efi"
    fi

    kver="$(find "$TARGET/usr/lib/modules" -mindepth 1 -maxdepth 1 -printf '%f\n' | sort -V | tail -n 1)"
    if [[ ! -f "$TARGET/boot/vmlinuz-$kver" ]]; then
        kernels=("$LIVE_MEDIUM"/live/vmlinuz*)
        cp "${kernels[0]}" "$TARGET/boot/vmlinuz-$kver"
    fi

    {
        echo "UUID=$(blkid -s UUID -o value "$ROOT_PART") / ext4 defaults,noatime,errors=remount-ro 0 1"
        if [[ -n $ESP_PART ]]; then
            echo "UUID=$(blkid -s UUID -o value "$ESP_PART") /boot/efi vfat umask=0077 0 1"
        fi
    } > "$TARGET/etc/fstab"

    echo "$NEW_HOST" > "$TARGET/etc/hostname"
    printf '127.0.0.1\tlocalhost\n127.0.1.1\t%s\n::1\tlocalhost ip6-localhost ip6-loopback\n' \
        "$NEW_HOST" > "$TARGET/etc/hosts"
    : > "$TARGET/etc/machine-id"
    ln -sfn "/usr/share/zoneinfo/$TIMEZONE" "$TARGET/etc/localtime"
    echo "$TIMEZONE" > "$TARGET/etc/timezone"

    for dir in dev proc sys; do
        mount --rbind "/$dir" "$TARGET/$dir"
        mount --make-rslave "$TARGET/$dir"
    done
    mkdir -p "$TARGET/run/udev"
    mount --bind /run/udev "$TARGET/run/udev"

    step 80 "Removing live-only components"
    for pkg in live-boot live-boot-initramfs-tools live-config live-config-systemd live-tools; do
        if in_target dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q 'ok installed'; then
            live_pkgs+=("$pkg")
        fi
    done
    if (( ${#live_pkgs[@]} > 0 )); then in_target apt-get purge -y "${live_pkgs[@]}"; fi
    rm -f "$TARGET/usr/local/bin/litedesk-install" \
        "$TARGET/usr/share/applications/litedesk-install.desktop" \
        "$TARGET/etc/skel/Desktop/litedesk-install.desktop"

    step 84 "Creating your account"
    for group in sudo audio video plugdev netdev cdrom input; do
        if grep -q "^$group:" "$TARGET/etc/group"; then groups+=("$group"); fi
    done
    in_target useradd --create-home --shell /bin/bash \
        --groups "$(IFS=,; echo "${groups[*]}")" "$NEW_USER"
    printf '%s:%s\n' "$NEW_USER" "$PASSWORD" | in_target chpasswd

    step 87 "Creating the 4 GB swap file"
    in_target /usr/local/bin/litedesk-setup swap --no-activate
    if [[ $INSTALL_APPS == yes ]]; then
        in_target /usr/local/bin/litedesk-setup enable-firstboot
    fi

    step 90 "Building the boot image"
    rm -f "$TARGET"/boot/initrd.img*
    in_target update-initramfs -c -k "$kver"

    step 95 "Installing the GRUB boot loader"
    if [[ ! -f "$TARGET/etc/default/grub" ]]; then
        printf '%s\n' 'GRUB_DEFAULT=0' 'GRUB_TIMEOUT=3' 'GRUB_DISTRIBUTOR="LiteDesk"' \
            'GRUB_CMDLINE_LINUX_DEFAULT="quiet"' 'GRUB_CMDLINE_LINUX=""' \
            > "$TARGET/etc/default/grub"
    fi
    if [[ $MODE == manual ]]; then
        echo 'GRUB_DISABLE_OS_PROBER=false' >> "$TARGET/etc/default/grub"
    fi
    # Regenerate the boot menu whenever the kernel is updated.
    for dir in postinst.d postrm.d; do
        hook="$TARGET/etc/kernel/$dir/zz-update-grub"
        if [[ ! -e $hook ]]; then
            mkdir -p "${hook%/*}"
            printf '#!/bin/sh\nexec update-grub\n' > "$hook"
            chmod 755 "$hook"
        fi
    done

    if [[ $FIRMWARE == uefi ]]; then
        if [[ $MODE == erase ]]; then
            # Fallback path first, so the disk boots even if the firmware
            # refuses to store a boot entry.
            in_target grub-install --target=x86_64-efi --efi-directory=/boot/efi --removable --recheck
            in_target grub-install --target=x86_64-efi --efi-directory=/boot/efi \
                --bootloader-id=LiteDesk --recheck || echo "Warning: no firmware boot entry"
        else
            in_target grub-install --target=x86_64-efi --efi-directory=/boot/efi \
                --bootloader-id=LiteDesk --recheck
        fi
    else
        in_target grub-install --target=i386-pc --recheck "$DISK"
    fi
    in_target update-grub

    sync
    step 100 "Installation complete"
}

cleanup() {
    if mountpoint -q "$SOURCE"; then umount "$SOURCE" || umount -l "$SOURCE" || true; fi
    if mountpoint -q "$TARGET"; then umount -R "$TARGET" || umount -lR "$TARGET" || true; fi
}

# ---- Main -------------------------------------------------------------------
[[ -f $SQUASHFS ]] || fail "This installer only works from the LiteDesk live USB or CD."
exec 9>"$LOCK"
flock -n 9 || fail "Setup is already running."
: > "$LOG"
chmod 600 "$LOG"
trap cleanup EXIT

FIRMWARE=bios
[[ -d $EFI_DIR ]] && FIRMWARE=uefi

ui --question --ok-label="Next" --cancel-label="Cancel" \
    --text="<b>Welcome to LiteDesk OS</b>\n\nThis wizard installs the system to a hard drive or virtual disk.\nBoot mode: <b>${FIRMWARE^^}</b>\n\nBack up important files before you continue." || exit 0

MODE="$(ui --list --radiolist --height=260 --text="How should the drive be partitioned?" \
    --column="" --column="id" --column="Option" --hide-column=2 --print-column=2 \
    TRUE erase "Erase a whole drive and partition it automatically" \
    FALSE manual "Manual: edit partitions in GParted, then choose them")" || exit 0

case $MODE in
    erase) choose_disk ;;
    manual) manual_partitioning ;;
    *) fail "No partitioning option was selected." ;;
esac

ask_account
ask_options
confirm

set +e
(
    set -e
    trap '' PIPE
    do_install
) | ui --progress --percentage=0 --auto-close --no-cancel --text="Starting installation..."
status=${PIPESTATUS[0]}
set -e
cleanup

if (( status != 0 )); then
    zenity --text-info --title="$TITLE - installation failed (log)" \
        --filename="$LOG" --width=760 --height=500 || true
    exit 1
fi

if ui --question --ok-label="Restart now" --cancel-label="Later" \
    --text="<b>LiteDesk OS is installed.</b>\n\nRestart, and remove the USB drive or ISO when asked."; then
    systemctl reboot
fi
