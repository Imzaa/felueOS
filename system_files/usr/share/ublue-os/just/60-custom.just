# Install Nix via Determinate Nix Installer on the persistent /nix bind mount
install-nix:
    #!/usr/bin/env bash
    set -euo pipefail
    if ! mountpoint -q /nix; then
        sudo systemctl start nix.mount
    fi
    curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install linux

# Uninstall Nix via Determinate Nix Installer
uninstall-nix:
    #!/usr/bin/env bash
    set -euo pipefail
    /nix/nix-installer uninstall
