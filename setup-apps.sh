#!/usr/bin/env bash
# LiteDesk OS post-install setup.
#   sudo litedesk-setup                    swap + theme + apps
#   sudo litedesk-setup theme              Windows 11 style desktop
#   sudo litedesk-setup swap               4 GB swap file
#   sudo litedesk-setup apps               Discord and Sober (Roblox)
# Used internally: flathub, enable-firstboot, firstboot, swap --no-activate
set -Eeuo pipefail

# Third-party Windows 11 style icons (GPL-3.0). Replace "master" with a commit
# hash if you want every build to use exactly the same files.
ICON_THEME_REF="${ICON_THEME_REF:-master}"
ICON_THEME_URL="https://github.com/yeyushengfan258/Win11-icon-theme/archive/${ICON_THEME_REF}.tar.gz"
FLATHUB_URL="https://dl.flathub.org/repo/flathub.flatpakrepo"
SKEL=/etc/skel
STATE_DIR=/var/lib/litedesk

log() { echo "[litedesk-setup] $*"; }
warn() { echo "::warning::$*"; }
die() { echo "[litedesk-setup] ERROR: $*" >&2; exit 1; }
is_live() { [[ -d /run/live/medium ]]; }

# Write standard input to a file, creating parent folders.
put() {
    mkdir -p "$(dirname "$1")"
    cat > "$1"
}

# ---- Windows 11 style desktop -----------------------------------------------
install_icons() {
    [[ -f /usr/share/icons/Win11/index.theme ]] && return 0
    local tmp
    tmp="$(mktemp -d)"
    if curl -fsSL --retry 3 "$ICON_THEME_URL" -o "$tmp/icons.tar.gz" \
        && tar -xzf "$tmp/icons.tar.gz" -C "$tmp" --strip-components=1 \
        && (cd "$tmp" && bash ./install.sh -d /usr/share/icons -n Win11); then
        log "Icon theme installed"
    else
        warn "Windows 11 icon theme could not be installed; using Adwaita icons"
    fi
    rm -rf "$tmp"
}

write_panel() {
    local xml="$SKEL/.config/xfce4/xfconf/xfce-perchannel-xml"
    local panel="$SKEL/.config/xfce4/panel"

    # Layout: space | Start, Files, Browser, open windows | space | tray, clock
    put "$xml/xfce4-panel.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-panel" version="1.0">
  <property name="configver" type="int" value="2"/>
  <property name="panels" type="array">
    <value type="int" value="1"/>
    <property name="dark-mode" type="bool" value="false"/>
    <property name="panel-1" type="empty">
      <property name="position" type="string" value="p=10;x=0;y=0"/>
      <property name="position-locked" type="bool" value="true"/>
      <property name="length" type="uint" value="100"/>
      <property name="size" type="uint" value="48"/>
      <property name="icon-size" type="uint" value="28"/>
      <property name="background-style" type="uint" value="1"/>
      <property name="background-rgba" type="array">
        <value type="double" value="0.953"/>
        <value type="double" value="0.953"/>
        <value type="double" value="0.953"/>
        <value type="double" value="1.0"/>
      </property>
      <property name="plugin-ids" type="array">
        <value type="int" value="1"/>
        <value type="int" value="2"/>
        <value type="int" value="3"/>
        <value type="int" value="4"/>
        <value type="int" value="5"/>
        <value type="int" value="6"/>
        <value type="int" value="7"/>
        <value type="int" value="8"/>
        <value type="int" value="9"/>
        <value type="int" value="10"/>
      </property>
    </property>
  </property>
  <property name="plugins" type="empty">
    <property name="plugin-1" type="string" value="separator">
      <property name="expand" type="bool" value="true"/>
      <property name="style" type="uint" value="0"/>
    </property>
    <property name="plugin-2" type="string" value="whiskermenu"/>
    <property name="plugin-3" type="string" value="launcher">
      <property name="items" type="array">
        <value type="string" value="files.desktop"/>
      </property>
    </property>
    <property name="plugin-4" type="string" value="launcher">
      <property name="items" type="array">
        <value type="string" value="browser.desktop"/>
      </property>
    </property>
    <property name="plugin-5" type="string" value="tasklist">
      <property name="show-labels" type="bool" value="false"/>
      <property name="flat-buttons" type="bool" value="true"/>
      <property name="show-handle" type="bool" value="false"/>
    </property>
    <property name="plugin-6" type="string" value="separator">
      <property name="expand" type="bool" value="true"/>
      <property name="style" type="uint" value="0"/>
    </property>
    <property name="plugin-7" type="string" value="systray">
      <property name="square-icons" type="bool" value="true"/>
    </property>
    <property name="plugin-8" type="string" value="pulseaudio">
      <property name="enable-keyboard-shortcuts" type="bool" value="true"/>
    </property>
    <property name="plugin-9" type="string" value="clock">
      <property name="mode" type="uint" value="2"/>
      <property name="digital-layout" type="uint" value="1"/>
      <property name="digital-time-format" type="string" value="%l:%M %p"/>
      <property name="digital-date-format" type="string" value="%-m/%-d/%Y"/>
    </property>
    <property name="plugin-10" type="string" value="showdesktop"/>
  </property>
</channel>
EOF

    # Start menu
    put "$panel/whiskermenu-2.rc" <<'EOF'
favorites=chromium.desktop,thunar.desktop,xfce4-terminal.desktop,org.xfce.mousepad.desktop,xfce4-settings-manager.desktop,com.discordapp.Discord.desktop,org.vinegarhq.Sober.desktop,litedesk-roblox.desktop
button-icon=start-here
show-button-title=false
show-button-icon=true
launcher-show-name=true
launcher-show-description=false
view-mode=0
item-icon-size=4
menu-width=560
menu-height=620
EOF

    put "$panel/launcher-3/files.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=File Explorer
Exec=thunar
Icon=system-file-manager
Terminal=false
EOF

    put "$panel/launcher-4/browser.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Browser
Exec=chromium %U
Icon=chromium
Terminal=false
EOF
}

write_look() {
    local xml="$SKEL/.config/xfce4/xfconf/xfce-perchannel-xml"
    local icons=Adwaita
    [[ -f /usr/share/icons/Win11/index.theme ]] && icons=Win11

    put "$xml/xsettings.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xsettings" version="1.0">
  <property name="Net" type="empty">
    <property name="ThemeName" type="string" value="Arc"/>
    <property name="IconThemeName" type="string" value="$icons"/>
  </property>
  <property name="Gtk" type="empty">
    <property name="FontName" type="string" value="Open Sans 10"/>
    <property name="CursorThemeName" type="string" value="Adwaita"/>
  </property>
</channel>
EOF

    # Window buttons on the right; compositor off to save memory
    put "$xml/xfwm4.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfwm4" version="1.0">
  <property name="general" type="empty">
    <property name="theme" type="string" value="Arc"/>
    <property name="title_font" type="string" value="Open Sans 10"/>
    <property name="title_alignment" type="string" value="left"/>
    <property name="button_layout" type="string" value="O|HMC"/>
    <property name="use_compositing" type="bool" value="false"/>
    <property name="workspace_count" type="int" value="1"/>
  </property>
</channel>
EOF

    put "$SKEL/.config/gtk-3.0/gtk.css" <<'EOF'
/* LiteDesk: Windows 11 inspired taskbar and Start menu */
.xfce4-panel button {
  margin: 4px 2px;
  padding: 0 6px;
  border: none;
  border-radius: 6px;
  box-shadow: none;
  background-image: none;
  background-color: transparent;
  color: #1b1b1b;
}
.xfce4-panel button:hover { background-color: #ffffff; }
.xfce4-panel button:checked {
  background-color: #ffffff;
  box-shadow: inset 0 -3px #0067c0;
}
.xfce4-panel label { color: #1b1b1b; }
#whiskermenu-window {
  background-color: #f3f3f3;
  border: 1px solid #d0d0d0;
}
#whiskermenu-window entry { border-radius: 16px; padding: 6px 12px; }
#whiskermenu-window button { border-radius: 6px; }
EOF

    put /etc/lightdm/lightdm-gtk-greeter.conf <<EOF
[greeter]
theme-name=Arc
icon-theme-name=$icons
font-name=Open Sans 10
background=#0f4c81
EOF

    put /usr/share/backgrounds/litedesk/wallpaper.svg <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" width="1920" height="1080" viewBox="0 0 1920 1080">
  <defs>
    <linearGradient id="sky" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#cfe6fb"/>
      <stop offset="1" stop-color="#1e5aa8"/>
    </linearGradient>
  </defs>
  <rect width="1920" height="1080" fill="url(#sky)"/>
</svg>
EOF

    # Runs at login: wallpaper (once) and "trusted" flag for our desktop icons
    put /usr/local/bin/litedesk-session <<'EOF'
#!/usr/bin/env bash
sleep 3
wallpaper=/usr/share/backgrounds/litedesk/wallpaper.svg
marker="$HOME/.config/litedesk-wallpaper-set"
if [[ ! -e $marker ]]; then
    while read -r monitor; do
        base="/backdrop/screen0/monitor${monitor}/workspace0"
        xfconf-query -c xfce4-desktop -p "$base/last-image" -n -t string -s "$wallpaper"
        xfconf-query -c xfce4-desktop -p "$base/image-style" -n -t int -s 5
    done < <(xrandr --query | awk '/ connected/ {print $1}')
    touch "$marker"
fi
desktop="$(xdg-user-dir DESKTOP)"
for file in "$desktop"/litedesk-*.desktop; do
    [[ -f $file ]] || continue
    chmod +x "$file"
    gio set -t string "$file" metadata::xfce-exe-checksum "$(sha256sum "$file" | cut -d' ' -f1)"
done
EOF
    chmod 755 /usr/local/bin/litedesk-session

    put /etc/xdg/autostart/litedesk-session.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=LiteDesk session setup
Exec=/usr/local/bin/litedesk-session
OnlyShowIn=XFCE;
NoDisplay=true
EOF
}

write_roblox_shortcut() {
    put /usr/share/applications/litedesk-roblox.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Roblox (Website)
Comment=Open roblox.com in the browser
Exec=chromium --app=https://www.roblox.com/
Icon=applications-games
Terminal=false
Categories=Game;Network;
EOF
    mkdir -p "$SKEL/Desktop"
    install -m 0755 /usr/share/applications/litedesk-roblox.desktop "$SKEL/Desktop/litedesk-roblox.desktop"
}

apply_theme() {
    install_icons
    write_panel
    write_look
    write_roblox_shortcut

    # Run by a logged-in user with sudo: refresh that user's own settings too.
    local user="${SUDO_USER:-}" home
    if [[ -n $user && $user != root ]] && id "$user" >/dev/null 2>&1; then
        home="$(getent passwd "$user" | cut -d: -f6)"
        runuser -u "$user" -- cp -r "$SKEL/.config" "$SKEL/Desktop" "$home/"
        log "Theme copied to $home. Log out and back in to see it."
    fi
}

# ---- Swap -------------------------------------------------------------------
setup_swap() {
    local activate="$1" free_mb
    if is_live; then
        log "Live session: no swap file (compressed RAM swap is already active)"
        return 0
    fi
    if [[ ! -f /swapfile ]]; then
        free_mb="$(df -Pm / | awk 'NR==2 {print $4}')"
        if (( free_mb < 6144 )); then
            warn "Less than 6 GB free; swap file not created"
            return 0
        fi
        fallocate -l 4G /swapfile
        chmod 600 /swapfile
        mkswap /swapfile
    fi
    # Lower priority than zram, so fast compressed RAM is used first.
    grep -q '^/swapfile[[:space:]]' /etc/fstab || echo '/swapfile none swap sw,pri=10 0 0' >> /etc/fstab
    if [[ $activate == yes ]] && ! swapon --noheadings --show=NAME | grep -qx /swapfile; then
        swapon /swapfile
    fi
    log "4 GB swap file ready"
}

# ---- Flatpak apps -----------------------------------------------------------
add_flathub() {
    flatpak remote-add --system --if-not-exists flathub "$FLATHUB_URL"
}

# Let the "Play" button on roblox.com open Sober.
register_roblox_links() {
    local list=/etc/xdg/mimeapps.list
    grep -qs 'x-scheme-handler/roblox' "$list" && return 0
    mkdir -p "$(dirname "$list")"
    touch "$list"
    grep -qx '\[Default Applications\]' "$list" || echo '[Default Applications]' >> "$list"
    sed -i '/^\[Default Applications\]$/a x-scheme-handler/roblox=org.vinegarhq.Sober.desktop\nx-scheme-handler/roblox-player=org.vinegarhq.Sober.desktop' "$list"
}

add_app_shortcuts() {
    local exports=/var/lib/flatpak/exports/share/applications
    local entry id name user home
    for entry in com.discordapp.Discord:discord org.vinegarhq.Sober:sober; do
        id="${entry%%:*}"
        name="${entry##*:}"
        [[ -f "$exports/$id.desktop" ]] || continue
        install -D -m 0755 "$exports/$id.desktop" "$SKEL/Desktop/litedesk-$name.desktop"
        while read -r user home; do
            [[ -d $home ]] || continue
            runuser -u "$user" -- install -D -m 0755 "$exports/$id.desktop" "$home/Desktop/litedesk-$name.desktop"
        done < <(getent passwd | awk -F: '$3 >= 1000 && $3 < 60000 {print $1, $6}')
    done
}

install_apps() {
    local app failed=0
    if is_live; then
        echo "Install LiteDesk to a disk first: the live session has no room for these apps." >&2
        return 1
    fi
    add_flathub || return 1
    for app in com.discordapp.Discord org.vinegarhq.Sober; do
        log "Installing $app"
        flatpak install --system --noninteractive --or-update flathub "$app" || failed=1
    done
    register_roblox_links
    add_app_shortcuts
    if (( failed )); then
        warn "An app failed to install. Check the internet connection and run: sudo litedesk-setup apps"
    fi
    return "$failed"
}

# ---- First start after installation ------------------------------------------
enable_firstboot() {
    put /etc/systemd/system/litedesk-firstboot.service <<'EOF'
[Unit]
Description=LiteDesk first start: install Discord and Sober
Wants=network-online.target
After=network-online.target
ConditionPathExists=!/var/lib/litedesk/apps-installed

[Service]
Type=simple
Nice=10
ExecStart=/usr/local/bin/litedesk-setup firstboot

[Install]
WantedBy=multi-user.target
EOF
    systemctl enable litedesk-firstboot.service
}

firstboot() {
    local attempt
    exec >>/var/log/litedesk-setup.log 2>&1
    # Wait up to 10 minutes or so for a network (time to join Wi-Fi).
    for attempt in {1..60}; do
        curl -fsS --max-time 10 -o /dev/null "$FLATHUB_URL" && break
        log "Waiting for the network ($attempt/60)"
        sleep 10
    done
    setup_swap yes
    if install_apps; then
        mkdir -p "$STATE_DIR"
        touch "$STATE_DIR/apps-installed"
        log "First-start setup finished"
    else
        die "Apps not installed; will try again at the next start"
    fi
}

# ---- Main -------------------------------------------------------------------
(( EUID == 0 )) || die "run with sudo"

case "${1:-all}" in
    theme) apply_theme ;;
    flathub) add_flathub || warn "Flathub could not be added during the build" ;;
    swap)
        if [[ ${2:-} == --no-activate ]]; then setup_swap no; else setup_swap yes; fi
        ;;
    apps) install_apps ;;
    enable-firstboot) enable_firstboot ;;
    firstboot) firstboot ;;
    all)
        setup_swap yes
        apply_theme
        install_apps
        ;;
    *) die "unknown command: $1 (use theme, swap, apps or nothing)" ;;
esac
