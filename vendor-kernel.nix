{
  lib,
  stdenvNoCC,
  buildPackages,
  features ? { },
  kernelPatches ? [ ],
  randstructSeed ? "",
}:

assert lib.assertMsg (kernelPatches == [ ] && randstructSeed == "")
  "The prebuilt Orange Pi kernel cannot apply kernel patches or change its RANDSTRUCT seed.";

let
  release = "6.6.63-ky";
  archive = buildPackages.fetchurl {
    url = "https://github.com/itamarjp/alpine-orangepi-rv2/releases/download/kernel-6.6.63-ky/Orangepirv2_1.0.0_ubuntu_noble_server_linux6.6.63.7z";
    sha256 = "edc1d18e83e9cb509eb12dbab162555269b8255f64636a33e0ca8fcd33d865af";
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "linux-orangepi-rv2";
  version = "6.6.63";

  outputs = [ "out" "modules" "firmware" ];
  nativeBuildInputs = with buildPackages; [ _7zz e2fsprogs.bin util-linux gzip kmod ];
  dontStrip = true;
  dontPatchELF = true;

  buildCommand = ''
    bash ${./extract-kernel.sh} "${archive}" "${release}"
  '';

  passthru = {
    inherit features;
    modDirVersion = release;
    target = "Image";
    configfile = "${finalAttrs.finalPackage}/config";
    # Checked against the vendor config by extract-kernel.sh.
    config = {
      isSet = option: option == "MODULES";
      isYes = option: option == "MODULES";
    };
  };

  meta = {
    homepage = "https://github.com/orangepi-xunlong/linux-orangepi/tree/orange-pi-6.6-ky";
    platforms = [ "riscv64-linux" ];
    license = lib.licenses.gpl2Only;
  };
})
