# Install Nix via Determinate Nix Installer on the persistent /nix bind mount
install-nix:
    #!/usr/bin/env bash
    set -euo pipefail
    if ! mountpoint -q /nix; then
        sudo systemctl start nix.mount
    fi
    # --no-modify-profile avoids writing to read-only /usr/share/fish/vendor_conf.d;
    # FelueOS ships /etc/profile.d/nix-daemon.sh and /etc/fish/conf.d/nix.fish instead.
    curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install linux --no-modify-profile

# Uninstall Nix via Determinate Nix Installer
uninstall-nix:
    #!/usr/bin/env bash
    set -euo pipefail
    /nix/nix-installer uninstall

# Re-run DMS setup for Niri with Kitty (backs up existing config.kdl)
setup-dms-niri:
    #!/usr/bin/env bash
    set -euo pipefail
    rm -f "${XDG_STATE_HOME:-$HOME/.local/state}/felueos"/dms-niri-initialized*
    /usr/libexec/felueos-dms-niri-init
    echo "DMS Niri config initialized. Run 'niri validate' to verify."

# Check or reinstall Dux Files as the user FileChooser portal
check-dfiles-portal:
    #!/usr/bin/env bash
    set -euo pipefail
    dfiles portal status || true
