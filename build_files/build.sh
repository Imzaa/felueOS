#!/bin/bash
set -ouex pipefail

# Copy any custom files from system_files/ into the image root
cp -avf "/ctx/system_files"/. /

### 1. Sanity-check base image (Bazzite DX NVIDIA provides NVIDIA, Steam, dev tools, and KDE Plasma)
rpm -q steam
[[ -n "$(rpm -qa '*nvidia*')" ]]

### 2. Native Firefox + Niri + Wayland portals
# Bazzite ships openh264 (epoch 1:) and multimedia libs from negativo17 fedora-multimedia,
# so Firefox, Wine, and FreeRDP/WinBoat need the matching negativo17 repo enabled during build.
REPOLIST="$(dnf5 repolist --all)"
MM_REPO="$(printf '%s\n' "$REPOLIST" | awk '/^(negativo17-)?fedora-multimedia[[:space:]]/ && !seen {print $1; seen=1}')"
if [[ -n "$MM_REPO" ]]; then
    MM_REPO_ARGS=(--enable-repo="${MM_REPO}")
else
    MM_REPO_ARGS=(
        --repofrompath 'negativo17-multimedia,https://negativo17.org/repos/multimedia/fedora-$releasever/$basearch/'
        --nogpgcheck
    )
fi

dnf5 -y "${MM_REPO_ARGS[@]}" install \
    firefox \
    niri \
    xwayland-satellite \
    accountsservice \
    xdg-desktop-portal-gnome \
    xdg-desktop-portal-gtk

### 3. DMS (Dux Modular Shell) via Dux Labs COPR
dnf5 -y copr enable duxlabs/dux-repo
dnf5 -y copr enable duxlabs/dms

dnf5 -y install \
    dms \
    matugen

dnf5 -y copr disable duxlabs/dux-repo
dnf5 -y copr disable duxlabs/dms

### 4. Umbriel + Umbriel Portal + Ghostty + ASUS ROG tools + WinBoat via Terra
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
if printf '%s\n' "$REPOLIST" | grep -E '^terra-mesa[[:space:]]' >/dev/null; then
    TERRA_ARGS+=(--enable-repo=terra-mesa)
fi

# Explicitly include podman-compose + freerdp alongside winboat so winboat's
# ((moby-engine and docker-compose) or (podman and podman-compose)) requirement
# resolves via podman without colliding with bazzite-dx's docker-ce, while
# supporting both Docker and Podman backends.
dnf5 -y "${TERRA_ARGS[@]}" "${MM_REPO_ARGS[@]}" install \
    umbriel \
    xdg-desktop-portal-umbriel \
    ghostty \
    asusctl \
    rog-control-center \
    winboat \
    freerdp \
    podman-compose

### 5. Standalone Wine support
# Enable Bazzite's Terra Mesa + negativo17 multimedia repos so Wine's 64-bit/32-bit
# graphics and codec dependencies match the base image.
dnf5 -y "${TERRA_ARGS[@]}" "${MM_REPO_ARGS[@]}" install \
    wine

# Bazzite already ships a pinned /usr/bin/winetricks script directly; only install the RPM if absent
if [[ ! -x /usr/bin/winetricks ]]; then
    dnf5 -y install winetricks
fi

# Verify Wine and WinBoat tooling are installed
rpm -q wine winboat freerdp podman-compose
command -v wine
command -v winetricks
command -v winboat

# Keep third-party Terra repos disabled on the final booted image
for repo in /etc/yum.repos.d/terra*.repo; do
    if [[ -f "$repo" ]]; then
        sed -i 's/^enabled=1/enabled=0/' "$repo"
    fi
done

### 6. Portal routing & per-compositor DMS autostart
mkdir -p /usr/share/xdg-desktop-portal

if [[ ! -f /usr/share/xdg-desktop-portal/niri-portals.conf ]]; then
    cat <<'EOF' >/usr/share/xdg-desktop-portal/niri-portals.conf
[preferred]
default=gnome;gtk
org.freedesktop.impl.portal.Access=gtk
org.freedesktop.impl.portal.Notification=gtk
org.freedesktop.impl.portal.Secret=gnome-keyring
EOF
fi

if [[ ! -f /usr/share/xdg-desktop-portal/umbriel-portals.conf ]]; then
    cat <<'EOF' >/usr/share/xdg-desktop-portal/umbriel-portals.conf
[preferred]
default=umbriel;gtk
EOF
fi

# Bind DMS only to Niri / Umbriel user services so it never launches inside KDE Plasma
if [[ -f /usr/lib/systemd/user/dms.service ]]; then
    systemctl --global disable dms.service 2>/dev/null || true
    if [[ -f /usr/lib/systemd/user/niri.service ]]; then
        systemctl --global add-wants niri.service dms.service
    fi
    if [[ -f /usr/lib/systemd/user/umbriel.service ]]; then
        systemctl --global add-wants umbriel.service dms.service
    fi
fi

# Verify Wayland sessions are registered for the login manager (Niri, Umbriel, KDE Plasma)
ls -l /usr/share/wayland-sessions/

# Register FelueOS distro logo in os-release (for KDE About / system info)
if [[ -f /usr/lib/os-release ]]; then
    if grep -q '^LOGO=' /usr/lib/os-release; then
        sed -i 's/^LOGO=.*/LOGO=felueos-logo/' /usr/lib/os-release
    else
        echo 'LOGO=felueos-logo' >> /usr/lib/os-release
    fi
fi

# Pre-create /nix mountpoint for persistent /var/nix bind mount (works with composefs read-only root)
mkdir -p /nix
systemctl enable nix.mount

systemctl enable docker.socket
systemctl enable podman.socket
dnf5 clean all
