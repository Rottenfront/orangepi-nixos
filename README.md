# Orange Pi RV2 NixOS disk images

This flake builds a NixOS 26.11 RISC-V disk image with the Orange Pi
`6.6.63-ky` kernel, its RV2 device tree, matching modules and vendor firmware.
The USB target includes the USB host and storage drivers needed to mount its
root filesystem from the USB drive. Both targets include the SpacemiT
`esos.elf` firmware in the initrd. The system starts an Xfce desktop with
software rendering, USB keyboard and mouse support, NetworkManager,
Bluetooth, and PipeWire. Video output, audio, wireless and other board
peripherals need testing on the target hardware.

Each image uses GPT with a FAT boot partition and an ext4 root partition.
NixOS expands the root partition on first boot. The USB and NVMe images use
different filesystem labels, so the two drives can be attached together.
Use a target drive with 512-byte logical sectors.

## Build

Build both images from this directory on a networked Linux host with Nix installed.

```sh
nix --extra-experimental-features 'nix-command flakes' build 'path:.#images' -o result-images
```

Both files are available under `result-images/sd-image/`.

- `nixos-orangepi-rv2-usb.img.zst`
- `nixos-orangepi-rv2-nvme.img.zst`

For individual builds, give each image its own output link. Nix updates
the default `result` symlink on each build that uses it.

```sh
nix --extra-experimental-features 'nix-command flakes' build 'path:.#usb' -o result-usb
nix --extra-experimental-features 'nix-command flakes' build 'path:.#nvme' -o result-nvme
```

The individual images are under `result-usb/sd-image/` and `result-nvme/sd-image/`.
Keep `flake.lock` for repeat builds. On an x86-64 or AArch64 host the flake
cross-compiles the NixOS userspace. RISC-V builds require substantial disk space and time.

The build extracts the vendor kernel, DTBs, modules and firmware from a
checksummed copy of the Orange Pi Ubuntu server archive. NixOS supplies
the initrd and root filesystem. [Archive provenance and checksum](https://github.com/itamarjp/alpine-orangepi-rv2#kernel-asset) · [Orange Pi kernel source](https://github.com/orangepi-xunlong/linux-orangepi/commit/ae9e974)

## Flash the USB drive

The RV2 boots USB storage through OpenSBI and U-Boot in its SPI flash. The
firmware must support USB mass storage. If SPI was erased, follow the vendor
firmware recovery procedure before trying to boot the drive. [Orange Pi RV2 SPI and USB boot instructions](https://www.manualslib.com/manual/4029249/Orange-Pi-Rv2.html?page=32)

Attach the USB drive to a Linux machine. Use
`lsblk -o NAME,SIZE,MODEL,LOG-SEC,MOUNTPOINTS` to identify it and unmount
any mounted partitions on it. Replace `/dev/disk/by-id/YOUR_USB_DRIVE` with
the path to the whole USB drive. Flashing the disk image overwrites the
drive's partition table and data.

```bash
set -o pipefail
image=result-images/sd-image/nixos-orangepi-rv2-usb.img.zst
zstd -t < "$image" &&
  zstd -dc < "$image" |
  sudo dd of=/dev/disk/by-id/YOUR_USB_DRIVE bs=16M conv=fsync status=progress
```

Plug the drive into a USB 3.0 port on the RV2 and attach HDMI and a USB
keyboard. On the first boot the HDMI console prompts for a password for the
local administrator `rv2`, then starts the graphical login. The system runs
from the USB drive with persistent storage.

If U-Boot starts without finding the image, interrupt it via the 3.3 V debug
UART at 115200 baud, 8N1. With the target drive visible as USB storage
device 0, try these commands for one boot. [RV2 serial wiring](https://www.manualslib.com/manual/4029249/Orange-Pi-Rv2.html?page=46) · [U-Boot extlinux commands](https://docs.u-boot.org/en/v2026.10/usage/pxe.html)

```text
usb start
usb storage
printenv pxefile_addr_r
sysboot usb 0:1 fat ${pxefile_addr_r} /extlinux/extlinux.conf
```

## Boot from NVMe

Flash the NVMe image with the same procedure, using the NVMe image filename
and the path to the whole target SSD. The board's SPI U-Boot must support
NVMe. For a one-time manual boot from NVMe device 0, use the commands below.
[Orange Pi RV2 NVMe boot instructions](https://www.manualslib.com/manual/4029249/Orange-Pi-Rv2.html?page=28) · [U-Boot NVMe commands](https://docs.u-boot.org/en/v2024.01/develop/driver-model/nvme.html)

```text
nvme scan
nvme info
printenv pxefile_addr_r
sysboot nvme 0:1 fat ${pxefile_addr_r} /extlinux/extlinux.conf
```

Both images keep the extlinux menu and generation files on `/boot/firmware`.

## Rebuild the installed NVMe system

New NVMe images include editable configuration files under `/etc/nixos`.
For an existing installation with an empty `/etc/nixos`, copy
`orangepi-rv2-nvme-config.tar.gz` to the board and extract it there.
If the directory already contains a configuration you use, extract to a
separate directory and point `--flake` there.

```sh
sudo install -d /etc/nixos
sudo tar -xzf ~/orangepi-rv2-nvme-config.tar.gz -C /etc/nixos
```

Edit `configuration.nix` for settings specific to this installation.
The board defaults, package list, and kernel settings are in `rv2.nix`.
The NVMe configuration uses the image's `NIXOS_RV2` and `RV2BOOT` filesystem labels.

```sh
nixos-rebuild dry-build --flake 'path:/etc/nixos#orangepi-rv2'
sudo nixos-rebuild switch --flake 'path:/etc/nixos#orangepi-rv2'
```

The native rebuild may need RISC-V builds of packages such as LLVM. If your
x86-64 build PC is accessible over SSH and can exchange Nix store paths with
the RV2, use the cross configuration from the board to reuse its cross-built
packages. Replace `user@build-pc` with your builder's SSH login.

```sh
nixos-rebuild switch --no-reexec --flake 'path:/etc/nixos#orangepi-rv2-x86_64' \
  --build-host user@build-pc --ask-elevate-password
```
