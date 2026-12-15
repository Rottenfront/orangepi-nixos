{ config, lib, pkgs, ... }:

let
  requiredUsbModules = [ "sd_mod" "usb_storage" "xhci_hcd" "xhci_plat_hcd" "dwc3" ];
in
{
  image.baseName = "nixos-orangepi-rv2-usb";

  sdImage = {
    rootVolumeLabel = "NIXOS_RV2_USB";
    rootPartitionUUID = "880551b5-b3b2-4323-bb5d-ec255c3c0eff";
    firmwarePartitionName = "RV2USBBOOT";
    firmwarePartitionID = "0x52563255";

    # Check the completed initrd module tree, including its built-in modules.
    populateFirmwareCommands = lib.mkBefore ''
      for module in ${lib.escapeShellArgs requiredUsbModules}; do
        ${lib.getExe' pkgs.buildPackages.kmod "modprobe"} --config /dev/null \
          --dirname ${config.system.build.modulesClosure} \
          --set-version ${config.boot.kernelPackages.kernel.modDirVersion} \
          --show-depends "$module"
      done
    '';
  };

  boot.initrd = {
    # The vendor kernel can build the board drivers in. When modular, their
    # device-tree aliases bring them and their dependencies into the initrd.
    availableKernelModules = lib.mkForce (requiredUsbModules ++ [
      "uas"
      "of:Nusb3T(null)Cky,x1-dwc3"
      "of:NphyT(null)Cky,x1-combphy"
      "of:Nusb2phyT(null)Cky,usb2-phy"
      "of:Nusb3hubT(null)Cky,usb3-hub"
      "of:Nehci1T(null)Cky,mv-ehci"
    ]);
    allowMissingModules = true;
  };
}
