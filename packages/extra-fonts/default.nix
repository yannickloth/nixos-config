# Extra font families bundled in the repo: fonts copied from the family sync
# font drop that are not available as nixpkgs packages, plus popular Google
# Fonts families that are not packaged in the pinned nixpkgs channel.
{
  lib,
  stdenvNoCC,
}:

stdenvNoCC.mkDerivation {
  pname = "extra-fonts";
  version = "1";

  dontUnpack = true;
  dontBuild = true;

  installPhase = ''
    mkdir -p $out/share/fonts
    cp -r ${./files}/. $out/share/fonts/
  '';

  meta = with lib; {
    description = "Extra bundled font families";
    license = licenses.unfree;
    platforms = platforms.all;
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
