{
  description = "NixOS for the Orange Pi RV2 with the Orange Pi kernel";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs = { nixpkgs, ... }:
    let
      configuration = module: extraModules: nixpkgs.lib.nixosSystem {
        modules = [ module ] ++ extraModules;
      };
      nvmeConfiguration = configuration ./configuration.nix;
      usbConfiguration = extraModules: configuration ./rv2.nix ([ ./rv2-usb.nix ] ++ extraModules);
      installNvmeConfiguration = { lib, ... }: {
        sdImage.populateRootCommands = lib.mkAfter ("\n" + lib.concatMapStrings (file: ''
          install -Dm644 ${file} files/etc/nixos/${baseNameOf file}
        '') [
          ./configuration.nix
          ./flake.nix
          ./flake.lock
          ./rv2.nix
          ./rv2-usb.nix
          ./vendor-kernel.nix
          ./extract-kernel.sh
        ]);
      };
    in {
      nixosConfigurations = {
        orangepi-rv2 = nvmeConfiguration [ ];
        orangepi-rv2-x86_64 = nvmeConfiguration [ { nixpkgs.buildPlatform = "x86_64-linux"; } ];
        orangepi-rv2-usb = usbConfiguration [ ];
      };

      packages = nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" "riscv64-linux" ] (
        system:
        let
          buildPlatform = { nixpkgs.buildPlatform = system; };
          target = nvmeConfiguration [ buildPlatform installNvmeConfiguration ];
          usbTarget = usbConfiguration [ buildPlatform ];
          nvme = target.config.system.build.sdImage;
        in {
          default = nvme;
          inherit nvme;
          usb = usbTarget.config.system.build.sdImage;
          images = target.pkgs.buildPackages.linkFarm "orangepi-rv2-images" (
            map (cfg: {
              name = cfg.image.filePath;
              path = "${cfg.system.build.sdImage}/${cfg.image.filePath}";
            }) [ target.config usbTarget.config ]
          );
          vendor-kernel = target.config.system.build.kernel;
        }
      );
    };
}
