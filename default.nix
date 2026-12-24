{
  pkgs,
  lib ? pkgs.lib,
  nmLib,
}:

/**
  Builds the `modrinthMods` package set from the generated `mods/<loader>/*.json`
  lock files. For each loader (e.g. "fabric", "velocity") this exposes, per
  tracked mod:

    modrinthMods.<loader>.byVersion.<name>.<escapedVersion>   # every locked version, addressed directly
    modrinthMods.<loader>.latest.<name>                       # newest locked version overall
    modrinthMods.<loader>."<escapedGameVersion>".<name>       # newest version compatible with that game version
                                                                # (mirrors nix-minecraft's `fabricServers.fabric-1_21_10` style)

  Consumers pick whichever addressing style fits: `byGameVersion`-style
  lookups for "give me whatever lithium build works with 1.21.10", or
  `byVersion` to pin an exact release.
*/
let
  ourLib = import ./lib { inherit lib nmLib; };
  mkMod = pkgs.callPackage ./lib/mk-modrinth-mod.nix { };

  modsDir = ./mods;
  loaders = builtins.attrNames (builtins.readDir modsDir);

  mkModVersions =
    loaderDir: name:
    let
      locks = lib.importJSON (loaderDir + "/${name}.json");

      byVersion = lib.mapAttrs' (
        version: entry:
        lib.nameValuePair (ourLib.escapeVersion version) (mkMod {
          pname = name;
          inherit version;
          inherit (entry) url sha512;
        })
      ) locks;

      # Keyed by the *escaped* game version, so entries from different mods
      # line up under the same key when merged across a loader's mods below.
      # One pass over every (version, gameVersion) pair; the attr names need
      # only that pass, and each value (the newest matching version) is
      # computed lazily, when that mod is actually picked for that game version.
      byGameVersion =
        builtins.zipAttrsWith
          (_: versions: byVersion.${ourLib.escapeVersion (ourLib.latestByDate (lib.getAttrs versions locks))})
          (
            lib.concatLists (
              lib.mapAttrsToList (
                version: e: map (gv: { ${ourLib.escapeVersion gv} = version; }) e.gameVersions
              ) locks
            )
          );
    in
    {
      inherit byVersion byGameVersion;
      latest = byVersion.${ourLib.escapeVersion (ourLib.latestByDate locks)};
    };

  mkLoaderSet =
    loader:
    let
      loaderDir = modsDir + "/${loader}";
      lockFiles = lib.filterAttrs (n: t: t == "regular" && lib.hasSuffix ".json" n) (
        builtins.readDir loaderDir
      );
      modNames = map (f: lib.removeSuffix ".json" f) (builtins.attrNames lockFiles);

      byName = lib.genAttrs modNames (mkModVersions loaderDir);

      # Transpose name -> gv -> drv into gv -> name -> drv without forcing any drv.
      byGameVersion = builtins.zipAttrsWith (_: builtins.listToAttrs) (
        lib.mapAttrsToList (
          name: m:
          builtins.mapAttrs (_: drv: {
            inherit name;
            value = drv;
          }) m.byGameVersion
        ) byName
      );
    in
    {
      byVersion = lib.mapAttrs (_: m: m.byVersion) byName;
      latest = lib.mapAttrs (_: m: m.latest) byName;
    }
    // byGameVersion;
in
lib.genAttrs loaders mkLoaderSet
