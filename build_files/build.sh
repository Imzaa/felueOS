#!/bin/bash
set -ouex pipefail

# Copy custom files from system_files/ into the image root
cp -avf "/ctx/system_files"/. /
chmod 0755 /usr/libexec/felueos-dms-niri-init

### 1. Strip optional KDE & base bloat (keep minimal KDE Plasma + essentials)
BLOAT_CANDIDATES=(
    toolbox
    konsole
    kwrite
    kcharselect
    kdebugsettings
    kfind
    khelpcenter
    kjournald
    kmousetool
    krfb
    krdc
    kwalletmanager
    kwalletmanager5
    kde-connect
    kde-connect-libs
    kdeconnectd
    kde-connect-nautilus
    plasma-welcome
    plasma-disks
    plasma-vault
    plasma-thunderbolt
    elisa-player
    dragon
    gwenview
    okular
    skanpage
    kcalc
    kamoso
    kolourpaint
    filelight
    kcolorchooser
    kruler
    neochat
    xwaylandvideobridge
)

# Remove candidates one-by-one with core Plasma packages protected so DNF5
# automatically skips anything required by plasma-desktop / plasma-workspace.
PROTECTED_PKGS="plasma-desktop,plasma-workspace,kwin,kwin-wayland,plasma-login-manager,sddm,dolphin,plasma-systemsettings,xdg-desktop-portal-kde"
for pkg in "${BLOAT_CANDIDATES[@]}"; do
    if rpm -q "$pkg" >/dev/null 2>&1; then
        dnf5 -y --disablerepo='*' --setopt="protected_packages=${PROTECTED_PKGS}" remove "$pkg" || true
    fi
done

# Verify core minimal KDE Plasma components remain intact
rpm -q plasma-desktop plasma-workspace dolphin plasma-systemsettings xdg-desktop-portal-kde
command -v kwin_wayland

# If xwaylandvideobridge remains installed for any reason, restrict autostart to KDE only
if [[ -f /etc/xdg/autostart/org.kde.xwaylandvideobridge.desktop ]]; then
    if ! grep -q '^OnlyShowIn=' /etc/xdg/autostart/org.kde.xwaylandvideobridge.desktop; then
        echo 'OnlyShowIn=KDE;' >> /etc/xdg/autostart/org.kde.xwaylandvideobridge.desktop
    fi
fi

### 2. Install pre-built signed NVIDIA open drivers (ublue-os/akmods-nvidia-open)
IMAGE_NAME=kinoite /tmp/akmods-rpms/ublue-os/nvidia-install.sh
[[ -n "$(rpm -qa '*nvidia*')" ]]

# Ensure declarative Wayland/NVIDIA bootc kernel arguments exist
mkdir -p /usr/lib/bootc/kargs.d
if ! grep -rq 'nvidia-drm\.modeset=1' /usr/lib/bootc/kargs.d/ 2>/dev/null; then
    cat <<'EOF' >/usr/lib/bootc/kargs.d/10-felueos-nvidia.toml
kargs = [
  "rd.driver.blacklist=nouveau",
  "modprobe.blacklist=nouveau",
  "nvidia-drm.modeset=1",
  "nvidia-drm.fbdev=1",
]
EOF
fi

### 3. Detect multimedia repo (negativo17) after nvidia-install.sh
REPOLIST="$(dnf5 repolist --all)"
MM_REPO="$(printf '%s\n' "$REPOLIST" | awk '/^(negativo17-)?fedora-multimedia[[:space:]]/ && !seen {print $1; seen=1}')"
if [[ -n "$MM_REPO" ]]; then
    MM_REPO_ARGS=(--enable-repo="${MM_REPO}")
else
    MM_REPO_ARGS=()
fi

### 4. Distrobox + Podman + Kitty + Niri + Wayland portals & DMS system helpers
# Install niri without weak deps so Fedora doesn't pull in waybar, alacritty,
# fuzzel, mako, swaybg, or swaylock (DMS + Kitty replace them).
dnf5 -y "${MM_REPO_ARGS[@]}" install \
    firefox \
    distrobox \
    podman \
    kitty \
    xwayland-satellite \
    accountsservice \
    gnome-keyring \
    xdg-desktop-portal-gnome \
    xdg-desktop-portal-gtk \
    xdg-desktop-portal-kde \
    wl-clipboard \
    cliphist \
    brightnessctl \
    playerctl \
    ddcutil \
    qt6-qtmultimedia \
    fira-code-fonts

dnf5 -y --setopt=install_weak_deps=False install niri

# Ensure none of Niri's legacy bar/terminal/launcher weak deps remain
for pkg in waybar alacritty fuzzel mako swaybg swaylock; do
    if rpm -q "$pkg" >/dev/null 2>&1; then
        dnf5 -y --disablerepo='*' remove "$pkg" || true
    fi
done
rm -f /usr/lib/systemd/user/niri.service.wants/waybar.service

### 5. DMS (Dux Modular Shell) + Dux Files + DMS companions via Dux Labs COPR
dnf5 -y copr enable duxlabs/dux-repo
dnf5 -y copr enable duxlabs/dms

dnf5 -y install \
    dms \
    dux-files \
    matugen \
    cava \
    dgop \
    material-symbols-fonts

# Install dsearch (packaged as danksearch or dux-search) and Qt6 theming helper
dnf5 -y install danksearch || dnf5 -y install dux-search || true
dnf5 -y install qt6ct-kde || dnf5 -y install qt6ct || true

dnf5 -y copr disable duxlabs/dux-repo
dnf5 -y copr disable duxlabs/dms

### 6. Gaming stack: Steam + Wine + Winetricks + Bazzite-style gaming helpers
# Use fedora-workstation-repositories (rpmfusion-nonfree-steam, scoped strictly to steam)
# so Steam installs cleanly without colliding with negativo17 multimedia/NVIDIA repos.
if ! printf '%s\n' "$REPOLIST" | grep -E '^rpmfusion-nonfree-steam[[:space:]]' >/dev/null; then
    dnf5 -y install fedora-workstation-repositories
    REPOLIST="$(dnf5 repolist --all)"
fi

if printf '%s\n' "$REPOLIST" | grep -E '^rpmfusion-nonfree-steam[[:space:]]' >/dev/null; then
    STEAM_REPO_ARGS=(--enable-repo=rpmfusion-nonfree-steam)
else
    STEAM_REPO_ARGS=(
        --repofrompath 'negativo17-steam,https://negativo17.org/repos/steam/fedora-$releasever/$basearch/'
        --nogpgcheck
    )
fi

dnf5 -y "${STEAM_REPO_ARGS[@]}" "${MM_REPO_ARGS[@]}" install \
    steam \
    steam-devices \
    gamescope \
    gamemode.x86_64 \
    gamemode.i686 \
    mangohud.x86_64 \
    mangohud.i686 \
    vulkan-tools \
    wine \
    winetricks

### 7. ASUS ROG tools + WinBoat + FreeRDP + podman-compose via Terra
if ! printf '%s\n' "$REPOLIST" | grep -E '^terra[[:space:]]' >/dev/null; then
    dnf5 -y install --nogpgcheck \
        --repofrompath 'terra,https://repos.fyralabs.com/terra$releasever' \
        terra-release \
        terra-gpg-keys
    REPOLIST="$(dnf5 repolist --all)"
fi

TERRA_ARGS=(--enable-repo=terra)
if printf '%s\n' "$REPOLIST" | grep -E '^terra-extras[[:space:]]' >/dev/null; then
    TERRA_ARGS+=(--enable-repo=terra-extras)
fi

dnf5 -y "${TERRA_ARGS[@]}" "${MM_REPO_ARGS[@]}" install \
    asusctl \
    rog-control-center \
    winboat \
    freerdp \
    podman-compose

# Keep third-party repos disabled on the final booted image
dnf5 config-manager setopt terra.enabled=0 terra-extras.enabled=0 rpmfusion-nonfree-steam.enabled=0 2>/dev/null || true
for repo in /etc/yum.repos.d/terra*.repo /etc/yum.repos.d/rpmfusion-nonfree-steam.repo; do
    if [[ -f "$repo" ]]; then
        sed -i 's/^enabled=1/enabled=0/' "$repo"
    fi
done

# Sanity-check key packages and commands
rpm -q \
    firefox \
    distrobox \
    podman \
    kitty \
    niri \
    dms \
    dux-files \
    wl-clipboard \
    cliphist \
    brightnessctl \
    playerctl \
    ddcutil \
    cava \
    steam \
    steam-devices \
    gamescope \
    gamemode.x86_64 \
    gamemode.i686 \
    mangohud.x86_64 \
    mangohud.i686 \
    wine \
    winetricks \
    winboat \
    freerdp \
    podman-compose \
    asusctl \
    asusctl-rog-gui
command -v dms
command -v firefox
command -v dfiles || command -v dux-files
command -v dgop
command -v kitty
command -v niri
command -v steam
command -v wine
command -v winetricks
command -v winboat
command -v rog-control-center

### 8. Niri portal routing (Dux Files -> KDE -> GTK for FileChooser; GNOME for ScreenCast)
# Detect exact portal name shipped by dux-files (typically dfiles.portal)
DFILES_PORTAL=""
for candidate in dfiles dux-files dev.duxlabs.files; do
    if [[ -f "/usr/share/xdg-desktop-portal/portals/${candidate}.portal" ]]; then
        DFILES_PORTAL="${candidate}"
        break
    fi
done

if [[ -n "$DFILES_PORTAL" ]]; then
    FILE_CHOOSER_PORTAL="${DFILES_PORTAL};kde;gtk"
else
    FILE_CHOOSER_PORTAL="kde;gtk"
fi

# Overwrite both /usr/share and /etc/xdg so Fedora's stock niri-portals.conf
# (which routes FileChooser to gnome/Nautilus) never takes precedence.
mkdir -p /usr/share/xdg-desktop-portal /etc/xdg/xdg-desktop-portal
for portal_dir in /usr/share/xdg-desktop-portal /etc/xdg/xdg-desktop-portal; do
    cat <<EOF >"${portal_dir}/niri-portals.conf"
[preferred]
default=gnome;gtk
org.freedesktop.impl.portal.FileChooser=${FILE_CHOOSER_PORTAL}
org.freedesktop.impl.portal.Access=gtk
org.freedesktop.impl.portal.Notification=gtk
org.freedesktop.impl.portal.Secret=gnome-keyring
EOF
done

### 9. Per-compositor DMS + Niri auto-init user services (never launches inside KDE Plasma)
if [[ -f /usr/lib/systemd/user/niri.service ]]; then
    if [[ -f /usr/lib/systemd/user/dms.service ]]; then
        systemctl --global disable dms.service 2>/dev/null || true
        systemctl --global add-wants niri.service dms.service
    fi
    if [[ -f /usr/lib/systemd/user/felueos-dms-niri-init.service ]]; then
        systemctl --global add-wants niri.service felueos-dms-niri-init.service
    fi
fi

# Verify Wayland sessions are registered for SDDM (Niri, KDE Plasma)
ls -l /usr/share/wayland-sessions/

### 10. Branding, persistent /nix mount, system services, and initramfs rebuild
if [[ -f /usr/lib/os-release ]]; then
    if grep -q '^LOGO=' /usr/lib/os-release; then
        sed -i 's/^LOGO=.*/LOGO=felueos-logo/' /usr/lib/os-release
    else
        echo 'LOGO=felueos-logo' >> /usr/lib/os-release
    fi
fi

mkdir -p /nix
systemctl enable nix.mount
systemctl enable podman.socket
systemctl enable asusd.service 2>/dev/null || true

# Rebuild initramfs so NVIDIA open kernel modules are embedded in the bootc image
KERNEL_VERSION="$(rpm -q --queryformat='%{VERSION}-%{RELEASE}.%{ARCH}' kernel-core)"
export DRACUT_NO_XATTR=1
dracut --no-hostonly --kver "$KERNEL_VERSION" --reproducible --add ostree \
    -f "/usr/lib/modules/$KERNEL_VERSION/initramfs.img"
chmod 0600 "/usr/lib/modules/$KERNEL_VERSION/initramfs.img"

dnf5 clean all
