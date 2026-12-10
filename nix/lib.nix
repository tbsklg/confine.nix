let
  confineFor = pkgs: import ./confine.nix { inherit pkgs; };

  mkSandboxEnv = { pkgs, ... }@args:
    let
      inherit (pkgs) lib;

      cfg = (lib.evalModules {
        modules = [ ./options.nix (builtins.removeAttrs args [ "pkgs" ]) ];
      }).config;
      inherit (cfg) preset;
      inherit (confineFor pkgs) confine confine-client;

      resolvedAdapters = map (adapter: adapter pkgs) cfg.adapters;
      gateway = if cfg.gateway == null then null else cfg.gateway pkgs;

      gatewayEnv =
        let
          vars = if gateway == null then { } else preset.gatewayEnv.${gateway.name} or { };
          resolved = if lib.isFunction vars then vars gateway else vars;
        in
        lib.mapAttrsToList (name: value: { gateway = gateway.name; inherit name value; }) resolved;

      sandboxPackages = preset.packages pkgs ++ [ confine-client ] ++ cfg.packages;
      clashes = builtins.filter (adapter: builtins.elem adapter.package sandboxPackages) resolvedAdapters;

      bin = pkgs.buildEnv {
        name = "${cfg.name}-bin";
        paths = sandboxPackages;
      };
      shell = "${pkgs.bashInteractive}/bin/bash";
      closure = pkgs.closureInfo { rootPaths = [ bin pkgs.bashInteractive ]; };

      manifest = {
        inherit (cfg) name;
        preset = {
          inherit (preset) name env;
          setEnv = preset.setEnv pkgs;
          inherit gatewayEnv;
          profile.rules = preset.rules;
        };
        adapters = map
          (adapter: {
            inherit (adapter) name capabilities;
            binary = "${adapter.package}/bin/${adapter.binary}";
            env = adapter.env or [ ];
            setEnv = adapter.setEnv or { };
            secrets = adapter.secrets or { };
            files = adapter.files or { };
          })
          resolvedAdapters;
        gateway = if gateway == null then null else { inherit (gateway) name argv; env = gateway.env or { }; secrets = gateway.secrets or { }; files = gateway.files or { }; };
        inherit (cfg) filesystem;
        network.allow = lib.unique (preset.hosts ++ cfg.network.allow);
        inherit shell;
      };

      env = pkgs.linkFarm "${cfg.name}-env" [
        { name = "sandbox/bin"; path = "${bin}/bin"; }
        { name = "store-paths"; path = "${closure}/store-paths"; }
        { name = "confine.json"; path = (pkgs.formats.json { }).generate "confine.json" manifest; }
      ];

      label = lib.optionalString (preset.icon != "") "${preset.icon} " + cfg.name;
      backend = if gateway == null then "no gateway" else "gateway ${gateway.name}";

      launcher = pkgs.writeShellApplication {
        name = "confine-${cfg.name}";
        text = ''
          if [ -t 2 ]; then
            printf '%s\n' "${label} · ''${PWD/#"$HOME"/\~} · ${backend} · confine ${confine.version}" >&2
          fi
          exec ${confine}/bin/confine --env ${env} "$@"
        '';
      };
    in
    assert lib.assertMsg pkgs.stdenv.hostPlatform.isDarwin
      "confine: macOS only, ${pkgs.stdenv.hostPlatform.system} is not supported";
    assert lib.assertMsg (clashes == [ ])
      "confine: ${lib.concatMapStringsSep ", " (adapter: adapter.name) clashes} adapter packages must not be in packages; the broker runs them outside the sandbox";
    pkgs.symlinkJoin {
      name = cfg.name;
      paths = [ launcher ];
      passthru = { inherit env; };
      meta.mainProgram = "confine-${cfg.name}";
    };
in
{
  inherit mkSandboxEnv confineFor;
}
