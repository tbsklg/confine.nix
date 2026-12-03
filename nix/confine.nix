{ pkgs }:
let
  zig = pkgs.zig_0_16;

  confine = pkgs.stdenvNoCC.mkDerivation {
    pname = "confine";
    version = builtins.head (builtins.match ".*\n[[:space:]]*\.version = \"([^\"]+)\".*" (builtins.readFile ../build.zig.zon));
    src = pkgs.lib.fileset.toSource {
      root = ../.;
      fileset = pkgs.lib.fileset.unions [ ../build.zig ../build.zig.zon ../src ../templates ];
    };
    nativeBuildInputs = [ zig.hook pkgs.removeReferencesTo ];
    zigBuildFlags = [ "--sysroot" pkgs.apple-sdk.sdkroot ];
    zigCheckFlags = [ "--sysroot" pkgs.apple-sdk.sdkroot ];
    postFixup = ''
      remove-references-to -t ${zig} $out/bin/*
    '';
    disallowedReferences = [ zig ];
    meta.platforms = [ "aarch64-darwin" ];
  };

  tests = confine.overrideAttrs {
    pname = "confine-tests";
    doCheck = true;
    __darwinAllowLocalNetworking = true;
  };

  man = pkgs.runCommand "confine-man-${confine.version}" {
    nativeBuildInputs = [ pkgs.pandoc ];
    docs = pkgs.lib.fileset.toSource {
      root = ../docs;
      fileset = pkgs.lib.fileset.unions [ ../docs/confine.md ../docs/confine-client.md ../docs/confine.toml.md ];
    };
    filter = pkgs.writeText "man.lua" ''
      function Link(el) return el.content end
      function Header(el)
        if el.level == 2 then return pandoc.walk_block(el, { Str = function(s) return pandoc.Str(s.text:upper()) end }) end
      end
    '';
  } ''
    page() {
      mkdir -p $out/share/man/man$2
      awk -v name="$1" 'NR == 1 { next } NR == 3 { print "## Name\n\n" name " - " $0; next } { print }' $docs/$1.md \
        | pandoc -s -f markdown -t man --shift-heading-level-by=-1 --lua-filter $filter \
            -M title="$1" -M section=$2 -M header="confine manual" -M footer="confine ${confine.version}" \
            -o $out/share/man/man$2/$1.$2
    }
    page confine 1
    page confine-client 1
    page confine.toml 5
  '';

  confine-client = pkgs.runCommand "confine-client" { } ''
    mkdir -p $out/bin
    cp ${confine}/bin/confine-client $out/bin/
  '';
in
{
  inherit zig confine confine-client man tests;
}
