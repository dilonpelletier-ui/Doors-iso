# LiteDesk OS

A small 64-bit Debian 12 "Bookworm" live ISO with an XFCE desktop styled after
Windows 11, a graphical installer, and GitHub Actions doing the build.

```
.github/workflows/build.yml   builds the ISO and uploads it
build.sh                      live-build configuration
packages.list                 software in the ISO
install.sh                    graphical installer (zenity)
setup-apps.sh                 theme, swap file, Discord, Sober, Roblox shortcut
README.md                     this file
```

## 1. Put the files on GitHub

Create a new **public** repository, without a README. Public matters: the Free
plan gives private repositories only 500 MB of artifact storage, and the ISO is
larger than that.

From the folder that holds these files:

```bash
git init -b main
git add .
git commit -m "LiteDesk OS"
git remote add origin https://github.com/YOUR_NAME/YOUR_REPO.git
git push -u origin main
```

No Git? On the repository page use **Add file > Create new file**, type the full
file name (including `.github/workflows/build.yml`), paste the contents and
commit. Create `build.yml` last, so the first build sees every file.

## 2. Build

A push to `main` starts the build (README-only changes do not). To start it by
hand: **Actions > Build ISO > Run workflow**.

Expect roughly 20 to 40 minutes. The workflow fixes script permissions itself.

## 3. Download

Open the finished run, scroll to **Artifacts**, and download `litedesk-os-iso`.
Unzip it. You get the `.iso` and a checksum:

```bash
sha256sum -c litedesk-os-bookworm-amd64.iso.sha256        # Linux
Get-FileHash litedesk-os-bookworm-amd64.iso               # Windows PowerShell
```

Artifacts are deleted after 7 days. Run the workflow again to rebuild.

## 4. Boot

**VirtualBox:** new VM, type *Linux / Debian (64-bit)*, 1024 MB RAM or more, a
25 GB virtual disk, and the ISO in the optical drive. Start it.

**QEMU:**

```bash
qemu-img create -f qcow2 disk.qcow2 25G
qemu-system-x86_64 -enable-kvm -cpu host -m 1024 -smp 2 \
  -drive file=disk.qcow2,format=qcow2,if=virtio \
  -cdrom litedesk-os-bookworm-amd64.iso -boot d
```

**Real computer:** write the ISO to a USB stick with Rufus (choose *DD image
mode*) or balenaEtcher. **Turn Secure Boot off**: the installed system uses an
unsigned boot loader.

The live desktop logs in by itself. If asked, the user is `user`, password `live`.

## 5. Install

Double-click **Install LiteDesk OS** on the desktop and follow the pages:

1. Erase a whole drive (automatic), or partition by hand in GParted
2. Username, password, computer name, time zone
3. Whether to add Discord and Sober on first start
4. Confirm, wait, restart, remove the ISO or USB stick

The drive or partition needs 20 GB or more. The installer works offline.
Try it in a virtual machine before using it on a computer with data you care about.

## 6. After installing

If you chose the apps, they download in the background after the first start.
Watch progress, then log out and back in to see the new icons:

```bash
tail -f /var/log/litedesk-setup.log
```

Run the setup by hand at any time:

```bash
sudo litedesk-setup          # everything
sudo litedesk-setup apps     # only Discord and Sober
sudo litedesk-setup theme    # only the desktop look
sudo litedesk-setup swap     # only the 4 GB swap file
```

## What to expect on 1 GB of RAM

- The target is **under 400 MB used at idle**. It comes from XFCE with the
  compositor off, no recommended extras, and compressed swap in RAM (zram).
  It is a design target, not a measured figure. Check yours a minute after
  login with `free -m` (the "used" column).
- The desktop and one or two browser tabs are realistic. **Discord and Roblox
  are not comfortable on 1 GB**; use 4 GB or more for them. Swap prevents some
  crashes but is far slower than RAM.
- **Sober** (the unofficial Roblox runtime from VinegarHQ) needs a CPU with
  SSE4.1 (SSE4.2 recommended) and OpenGL ES 3.0 graphics. It usually does not
  run well, or at all, in a virtual machine without GPU passthrough.
- The Roblox website shortcut opens the site. Playing needs Sober.

## Good to know

- The taskbar uses the standard XFCE window buttons, so centring is
  approximate and a pinned app also shows its own button while open.
- Icons come from
  [Win11-icon-theme](https://github.com/yeyushengfan258/Win11-icon-theme),
  downloaded during the build. If that fails, the build continues with plain
  icons and shows a warning on the run page.
- Bookworm is now Debian's previous stable release. Keep installed systems
  updated with `sudo apt update && sudo apt upgrade` and `flatpak update`.
- This is not affiliated with Microsoft, Roblox or Discord.

## Troubleshooting

| Problem | What to do |
| --- | --- |
| `git push` rejected for the workflow file | Your access token needs the `workflow` scope |
| Build failed | Download the `build-log` artifact and search for `E:` |
| Artifact upload failed with a storage quota error | Make the repository public or delete old artifacts |
| Installer failed | It shows its log; the file is `/var/log/litedesk-install.log` |
| Installed system does not boot | Check Secure Boot is off and boot in the same mode (BIOS or UEFI) used to install |
| Apps did not appear | `sudo litedesk-setup apps`, then log out and in |

To build on your own Debian Bookworm machine:
`sudo apt install live-build && sudo ./build.sh`. The ISO lands in `output/`.
