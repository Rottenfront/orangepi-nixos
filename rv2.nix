{ config, lib, pkgs, modulesPath, ... }:

let
  vendorKernel = pkgs.callPackage ./vendor-kernel.nix { kernelPatches = [ ]; };
  throneForRv2 = pkgs.throne.overrideAttrs (old: let
    buildPkgs = pkgs.pkgsBuildBuild;
    cross = !pkgs.stdenv.buildPlatform.canExecute pkgs.stdenv.hostPlatform;
    spbProtoc = buildPkgs.stdenv.mkDerivation {
      pname = "throne-spb-protoc";
      inherit (old) version;
      src = "${old.src}/3rdparty/simple-protobuf";
      nativeBuildInputs = [ buildPkgs.cmake buildPkgs.ninja ];
      installPhase = ''
        runHook preInstall
        install -Dm755 src/spb-proto-compiler/spb-protoc "$out/bin/spb-protoc"
        runHook postInstall
      '';
    };
  in {
    cmakeFlags = old.cmakeFlags ++ lib.optionals cross [
      "-DQt6LinguistTools_DIR=${buildPkgs.qt6.qttools}/lib/cmake/Qt6LinguistTools"
    ];
    # Throne uses its bundled protobuf compiler to generate C++ during the build.
    postPatch = (old.postPatch or "") + lib.optionalString cross ''
      substituteInPlace 3rdparty/simple-protobuf/src/CMakeLists.txt \
        --replace-fail 'add_subdirectory(spb-proto-compiler)' \
          'add_executable(spb-protoc IMPORTED GLOBAL)
      set_target_properties(spb-protoc PROPERTIES IMPORTED_LOCATION "${spbProtoc}/bin/spb-protoc")'
    '';
    passthru = old.passthru // {
      core = old.passthru.core.overrideAttrs (core: {
        # The packaged pure-Go NaiveProxy backend needs a prebuilt Cronet
        # library, which is unavailable for this RISC-V build.
        tags = lib.subtractLists [ "with_naive_outbound" "with_purego" ] core.tags;
        preBuild = ''
          if [ -d vendor ]; then
            pushd gen
            protoc -I . --go_out=. --go-grpc_out=. libcore.proto
            popd

            VERSION_SINGBOX=$(go list -m -f '{{.Version}}' github.com/sagernet/sing-box)
            ldflags+=("-X 'github.com/sagernet/sing-box/constant.Version=$VERSION_SINGBOX'")
          fi
        '';
      });
    };
  });
in {
  imports = [ (modulesPath + "/installer/sd-card/sd-image.nix") ];

  nixpkgs.hostPlatform = "riscv64-linux";
  nixpkgs.overlays = [
    (_final: prev:
      let
        nativeResourceCompiler = "${lib.getDev prev.buildPackages.glib}/bin/glib-compile-resources";
        resourcePackages = lib.genAttrs [
          "thunar-unwrapped"
          "xfce4-panel"
          "xfce4-session"
          "xfce4-settings"
          "xfdesktop"
        ] (name: prev.${name}.overrideAttrs (old: {
          env = (old.env or { }) // {
            GLIB_COMPILE_RESOURCES = nativeResourceCompiler;
            # Thunar's Makefile queries pkg-config directly for this tool.
            PKG_CONFIG_GIO_2_0_GLIB_COMPILE_RESOURCES = nativeResourceCompiler;
          } // lib.optionalAttrs (name == "xfce4-session") {
            # The session manager invokes iceauth on the installed system.
            ICEAUTH = lib.getExe' prev.iceauth "iceauth";
          };
        }));
      in
      lib.optionalAttrs (prev.stdenv.buildPlatform != prev.stdenv.hostPlatform) (resourcePackages // {
        xdg-desktop-portal-xapp = prev.xdg-desktop-portal-xapp.overrideAttrs (old: {
          # Expose the generator without adding native GLib to pkg-config's search path.
          preConfigure = (old.preConfigure or "") + ''
            export PATH="${lib.getDev prev.buildPackages.glib}/bin:$PATH"
          '';
        });
        # SDL uses the C headers from ibusMinimal. The engine and CLI need
        # Vala bindings that this cross-build does not generate.
        ibusMinimal = prev.ibusMinimal.overrideAttrs (old: {
          configureFlags = old.configureFlags ++ [ "--disable-engine" ];
          postPatch = (old.postPatch or "") + ''
            substituteInPlace Makefile.am --replace-fail $'\ttools \\\n' ""
          '';
          doInstallCheck = false;
        });
        xfwm4 = prev.xfwm4.overrideAttrs (old: {
          # Resource generation runs on the builder, so use its SVG loader.
          postPatch = (old.postPatch or "") + ''
            substituteInPlace settings-dialogs/Makefile.am \
              --replace-fail '$(GLIB_COMPILE_RESOURCES)' \
                'GDK_PIXBUF_MODULE_FILE=${lib.getLib prev.buildPackages.librsvg}/lib/gdk-pixbuf-2.0/2.10.0/loaders.cache $(GLIB_COMPILE_RESOURCES)'
          '';
        });
        libopenraw = prev.libopenraw.overrideAttrs (old: let
          buildRust = prev.stdenv.buildPlatform.rust;
          hostRust = prev.stdenv.hostPlatform.rust;
          buildCC = prev.buildPackages.stdenv.cc;
          hostCC = prev.stdenv.cc;
        in {
          # Cargo runs its build scripts on the builder and links libmp4 for the RV2.
          depsBuildBuild = (old.depsBuildBuild or [ ]) ++ [ buildCC ];
          env = (old.env or { }) // {
            CARGO_BUILD_TARGET = hostRust.rustcTarget;
            "CARGO_TARGET_${buildRust.cargoEnvVarTarget}_LINKER" = "${buildCC}/bin/${buildCC.targetPrefix}cc";
            "CARGO_TARGET_${hostRust.cargoEnvVarTarget}_LINKER" = "${hostCC}/bin/${hostCC.targetPrefix}cc";
          };
          postPatch = (old.postPatch or "") + ''
            substituteInPlace configure configure.ac \
              --replace-fail CARGO_TARGET_SUBDIR=debug CARGO_TARGET_SUBDIR=${hostRust.cargoShortTarget}/debug \
              --replace-fail CARGO_TARGET_SUBDIR=release CARGO_TARGET_SUBDIR=${hostRust.cargoShortTarget}/release
          '';
          preBuild = (old.preBuild or "") + ''
            export CARGO_BUILD_JOBS="$NIX_BUILD_CORES"
          '';
        });
      }))
  ];
  networking.hostName = "orangepi-rv2";
  networking.networkmanager = {
    enable = true;
    # Match the vendor image for the AP6256's bcmdhd driver.
    wifi.scanRandMacAddress = false;
  };
  console.keyMap = "colemak";

  boot = {
    kernelPackages = lib.makeExtensible (_: {
      inherit (pkgs) stdenv;
      kernel = vendorKernel;
      kernelAtLeast = lib.versionAtLeast vendorKernel.version;
      kernelOlder = lib.versionOlder vendorKernel.version;
    });
    kernelParams = [
      "console=ttyS0,115200n8"
      "console=tty1"
      "earlycon=sbi"
      "rootwait"
      # Match the Orange Pi boot script for this vendor kernel.
      "clk_ignore_unused"
    ];
    # The vendor driver powers up the onboard AP6256 before SDIO can detect it.
    kernelModules = [ "bcmdhd" ];
    supportedFilesystems = lib.mkForce [ "ext4" "vfat" ];
    initrd = {
      includeDefaultModules = false;
      compressor = "gzip";
      availableKernelModules = lib.mkForce [ "nvme" "ext4" "vfat" ];
      extraFirmwarePaths = [ "esos.elf" ];
    };
    loader = {
      grub.enable = false;
      generic-extlinux-compatible = {
        enable = true;
        configurationLimit = 3;
        mirroredBoots = [ { path = "/boot/firmware"; } ];
      };
    };
  };

  hardware = {
    deviceTree = {
      enable = true;
      name = "ky/x1_orangepi-rv2.dtb";
    };
    enableAllHardware = lib.mkForce false;
    firmware = [ vendorKernel.firmware ];
    firmwareCompression = "none";
    bluetooth.enable = true;
  };

  image.baseName = lib.mkDefault "nixos-orangepi-rv2-nvme";
  sdImage = {
    rootVolumeLabel = lib.mkDefault "NIXOS_RV2";
    firmwarePartitionName = lib.mkDefault "RV2BOOT";
    firmwareSize = 512;
    populateRootCommands = "mkdir -p files/boot/firmware";
    populateFirmwareCommands = ''
      ${config.boot.loader.generic-extlinux-compatible.populateCmd} \
        -c ${config.system.build.toplevel} -d "$PWD/firmware"
      test -s firmware/extlinux/extlinux.conf
    '';
    # Keep the NixOS image builder's file systems and replace the partition table
    # with GPT so that the last partition can grow beyond 2 TiB.
    postBuildCommands = ''
      read -r bootStart bootSectors < <(partx -g -r -o START,SECTORS --nr 1 "$img")
      read -r rootStart rootSectors < <(partx -g -r -o START,SECTORS --nr 2 "$img")
      truncate -s +1M "$img"
      sfdisk --wipe never --wipe-partitions never --no-reread --no-tell-kernel "$img" <<EOF_TABLE
      label: gpt
      start=$bootStart, size=$bootSectors, type=uefi, name="RV2 boot"
      start=$rootStart, size=$rootSectors, type=linux, name="NixOS"
      EOF_TABLE
      sfdisk --verify "$img"
    '';
  };

  fileSystems."/boot/firmware".options = lib.mkForce [ "umask=0077" ];

  services.xserver = {
    enable = true;
    videoDrivers = [ "modesetting" "fbdev" ];
    desktopManager.xfce.enable = true;
  };
  services.displayManager.defaultSession = "xfce";
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
  };
  security.rtkit.enable = true;

  users.users.rv2 = {
    isNormalUser = true;
    description = "Orange Pi administrator";
    extraGroups = [ "wheel" "networkmanager" ];
  };

  # Set a password on the attached keyboard before the graphical login appears.
  systemd.services.rv2-set-password = {
    description = "Set the Orange Pi administrator password";
    wantedBy = [ "multi-user.target" ];
    before = [ "getty@tty1.service" "display-manager.service" ];
    after = [ "systemd-user-sessions.service" ];
    unitConfig.ConditionPathExists = "!/var/lib/rv2-setup/password-set";
    serviceConfig = {
      Type = "oneshot";
      StateDirectory = "rv2-setup";
      StateDirectoryMode = "0700";
      TTYPath = "/dev/tty1";
      StandardInput = "tty-force";
      StandardOutput = "tty";
      StandardError = "tty";
      TimeoutStartSec = "infinity";
    };
    script = ''
      echo "Set a password for the local administrator (rv2)."
      until ${lib.getExe' pkgs.shadow "passwd"} rv2; do
        echo "Try again."
        sleep 1
      done
      touch /var/lib/rv2-setup/password-set
    '';
  };

  # Bring up the desktop with software rendering on the vendor DRM driver.
  environment.sessionVariables.LIBGL_ALWAYS_SOFTWARE = "1";
  environment.systemPackages = with pkgs; [
    clang
    ethtool
    iw
    libdisplay-info # di-edid-decode
    libdrm.bin # modetest
    pciutils
    throneForRv2
    usbutils
    xray
  ];
  # Vendor RISC-V kernels can omit 32-bit compatibility and its ASLR knob.
  environment.etc."sysctl.d/55-nixos-aslr-entropy.conf".source = lib.mkForce (
    pkgs.runCommand "rv2-aslr-entropy.conf" { } ''
      awk -F= '
        $1 == "CONFIG_ARCH_MMAP_RND_BITS_MAX" { print "vm.mmap_rnd_bits=" $2 }
        $1 == "CONFIG_ARCH_MMAP_RND_COMPAT_BITS_MAX" { print "vm.mmap_rnd_compat_bits=" $2 }
      ' ${vendorKernel.configfile} > "$out"
    ''
  );
  documentation.nixos.enable = false;
  system.stateVersion = "26.11";
}
