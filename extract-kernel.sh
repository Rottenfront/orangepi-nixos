#!/usr/bin/env bash
set -euo pipefail

archive=$1
release=$2
mkdir vendor-image extracted
7zz e -y "-ovendor-image" "$archive" '*.img'

shopt -s nullglob
images=(vendor-image/*.img)
if (( ${#images[@]} != 1 )); then
    echo "Expected exactly one disk image in the Orange Pi archive" >&2
    exit 1
fi
disk=${images[0]}
partition_table=$(partx --raw --noheadings --output START,SECTORS "$disk")

# The vendor root contains both the DTBs under /boot and the modules.
while read -r start count; do
    if [[ $(blkid -p -O "$((start * 512))" -S "$((count * 512))" -s TYPE -o value "$disk") != ext4 ]]; then
        continue
    fi
    dd if="$disk" of=vendor-root.ext4 bs=512 skip="$start" count="$count" conv=sparse status=none
    debugfs -R "dump /boot/config-$release extracted/config" vendor-root.ext4
    if [[ -s extracted/config ]]; then
        break
    fi
done <<< "$partition_table"

for option in BINFMT_ELF BLK_DEV_INITRD RD_GZIP DEVTMPFS MODULES TMPFS PCI_X1_HOST; do
    if ! grep -Fxq "CONFIG_$option=y" extracted/config; then
        echo "Vendor config lacks CONFIG_$option=y" >&2
        exit 1
    fi
done

debugfs -R "dump /boot/vmlinuz-$release extracted/vmlinuz" vendor-root.ext4
debugfs -R "rdump /boot/dtb-$release extracted" vendor-root.ext4

for prefix in /usr/lib /lib; do
    debugfs -R "rdump $prefix/modules/$release extracted" vendor-root.ext4
    debugfs -R "rdump $prefix/firmware extracted" vendor-root.ext4
    if [[ -f extracted/$release/modules.builtin && -s extracted/firmware/esos.elf ]]; then
        break
    fi
done

mkdir -p "$out" "$modules/lib/modules" "$firmware/lib"
test -s "extracted/dtb-$release/ky/x1_orangepi-rv2.dtb"
test -s extracted/firmware/esos.elf
if gzip -t extracted/vmlinuz 2>/dev/null; then
    gzip -dc extracted/vmlinuz > "$out/Image"
else
    cp extracted/vmlinuz "$out/Image"
fi
# U-Boot booti uses the RISC-V Image header.
if [[ $(od -An -tx1 -j56 -N4 "$out/Image" | tr -d ' \n') != 52534305 ]]; then
    echo "Vendor kernel is missing the RISC-V Image header" >&2
    exit 1
fi

mv extracted/config "$out/config"
mv "extracted/dtb-$release" "$out/dtbs"
mv "extracted/$release" "$modules/lib/modules/$release"
rm -f "$modules/lib/modules/$release/"{build,source}
depmod -b "$modules" "$release"
for module in nvme ext4 vfat; do
    modprobe --config /dev/null -d "$modules" -S "$release" --show-depends "$module"
done
mv extracted/firmware "$firmware/lib/firmware"
