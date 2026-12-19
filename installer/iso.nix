# Offline, self-installing ISO for one target machine configuration.
#
# The target's fully built system closure and its disko partitioning script
# are baked into the ISO's nix store, so installing needs NO network, no
# flake evaluation and no git+ssh fetch of private inputs (arcade-launcher).
# Boot it, type `yes`, done.
#
# Build:  nix build .#installer-iso   (result/iso/*.iso)
# Flash:  sudo dd if=result/iso/*.iso of=/dev/sdX bs=4M status=progress oflag=sync
{ target, flakeSource, name }:
{ pkgs, lib, modulesPath, ... }:
let
  system = target.config.system.build.toplevel;
  diskoScript = target.config.system.build.diskoScript;
  targetDisk = target.config.disko.devices.disk.main.device;

  joybox-install = pkgs.writeShellApplication {
    name = "joybox-install";
    runtimeInputs = with pkgs; [ coreutils util-linux nixos-install-tools systemd ];
    text = ''
      if [ "$(id -u)" -ne 0 ]; then
        exec sudo "$0" "$@"
      fi

      echo
      echo "=============================================="
      echo "  JoyBox OS installer: ${name}"
      echo "=============================================="
      echo
      lsblk -o NAME,SIZE,MODEL,TYPE
      echo

      if [ ! -b "${targetDisk}" ]; then
        echo "ERROR: target disk ${targetDisk} not found on this machine."
        echo "This ISO is built for '${name}'. Dropping to a shell."
        exit 1
      fi

      if [ "''${1:-}" != "--yes" ]; then
        echo "This will WIPE ${targetDisk} and install JoyBox OS."
        read -rp "Type 'yes' to continue: " confirmation
        if [ "$confirmation" != "yes" ]; then
          echo "Aborted. Run 'joybox-install' to try again."
          exit 1
        fi
      fi

      echo "Partitioning ${targetDisk}..."
      ${diskoScript} --yes-wipe-all-disks

      echo "Installing system..."
      nixos-install --root /mnt --system ${system} --no-root-passwd --no-channel-copy

      echo "Copying configuration to /etc/nixos..."
      mkdir -p /mnt/etc/nixos
      cp -r ${flakeSource}/. /mnt/etc/nixos/
      chmod -R u+w /mnt/etc/nixos

      echo
      echo "Done! Remove the USB stick. Rebooting in 10 seconds (Ctrl+C to cancel)..."
      sleep 10
      systemctl reboot
    '';
  };
in
{
  imports = [ "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix" ];

  # Pre-bake everything the install needs into the ISO's store.
  isoImage.storeContents = [ system diskoScript flakeSource ];
  # Faster builds than the default xz, still reasonably small.
  isoImage.squashfsCompression = "zstd -Xcompression-level 6";
  image.baseName = lib.mkForce "joybox-${name}";

  environment.systemPackages = [ joybox-install ];

  console.keyMap = "de";

  # Auto-start the installer on tty1 (the minimal ISO autologins as `nixos`
  # who has passwordless sudo). Other TTYs stay normal shells for debugging.
  programs.bash.loginShellInit = ''
    if [ "$(tty)" = "/dev/tty1" ] && [ -z "''${JOYBOX_INSTALLER_RAN:-}" ]; then
      export JOYBOX_INSTALLER_RAN=1
      joybox-install || true
    fi
  '';
}
