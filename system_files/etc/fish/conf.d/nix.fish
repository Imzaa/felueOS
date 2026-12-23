# Load Determinate Nix profile in Fish if installed (installed with --no-modify-profile on immutable root)
if test -e /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.fish
    source /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.fish
end
