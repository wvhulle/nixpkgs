{
  config,
  lib,
  pkgs,
  ...
}:

let
  sottomanoConfig = config.programs.sottomano;
  sottomanoExecutable = lib.getExe sottomanoConfig.package;
  controlGroupNames = {
    containerControl = "sottomano-containers";
    hibernateDelayControl = "sottomano-hibernate-delay";
    tailnetPolicyReaders = "sottomano-tailnet-policy";
  };
  tailnetPolicyRuntimeDirectory = "sottomano-tailnet-policy";
  tailnetPolicyTokenPath = "/run/${tailnetPolicyRuntimeDirectory}/access-token";
  tailnetPolicyTokenServiceName = "sottomano-tailnet-policy-token";
  oauthClientCredentialName = "oauth-client";
  mintTailnetPolicyTokenCommand = lib.concatStringsSep " " [
    (lib.getExe pkgs.nushell)
    "--no-config-file"
    "${./mint-tailnet-policy-token.nu}"
    "/run/credentials/${tailnetPolicyTokenServiceName}.service/${oauthClientCredentialName}"
    tailnetPolicyTokenPath
  ];
  systemFiles =
    feature: group:
    pkgs.runCommand "sottomano-${feature}-system-files" { } ''
      ${sottomanoExecutable} system-files ${feature} --into $out \
        --group ${group} \
        --coreutils-bin ${pkgs.coreutils}/bin \
        --executable ${sottomanoExecutable}
    '';
in
{
  options.programs.sottomano = {
    enable = lib.mkEnableOption ''
      sottomano, panels, a workspace sidebar and notification toasts for niri, sway
      and Hyprland. Installs the bar with its systemd user unit and loads the
      drivetemp kernel module for SATA drive temperatures. The services the
      widgets read (fwupd, UPower, a power-profiles daemon) are yours to enable.
      Features that grant users extra rights each have their own toggle
    '';

    package = lib.mkPackageOption pkgs "sottomano" { };

    systemd = {
      enable =
        lib.mkEnableOption ''
          starting the bar through its systemd user unit, `sottomano.service`. Turn
          this off when the compositor configuration starts the bar instead
        ''
        // {
          default = true;
        };

      target = lib.mkOption {
        type = lib.types.str;
        default = "graphical-session.target";
        description = "The systemd user target that starts the bar.";
      };
    };

    shellIntegration.enable = lib.mkEnableOption ''
      the sottomanoctl hook in the system-wide bash, zsh and fish init. The hook
      reports each prompt and command to the bar, which labels terminal windows
      with their directory and command and shows a toast when a long command
      finishes in a window you are not looking at. Nushell has no system-wide
      init: add `use ''${config.programs.sottomano.package}/share/sottomanoctl/hooks/sottomano.nu *`
      to your nushell config. To open a terminal in the working directory of the
      focused or last focused terminal, bind `sottomanoctl terminal open` in your
      compositor configuration
    '';

    firefoxIntegration.enable = lib.mkEnableOption ''
      the Sottomano Browser Pages Firefox extension and its native messaging host
      sottomano-browser-host. The extension reports each Firefox window's site,
      favicon, sound, container and downloads, so the window list groups Firefox
      windows by site and mutes single tabs. Takes effect with
      {option}`programs.firefox.enable`
    '';

    cpuPowerReading.enable = lib.mkEnableOption ''
      reading CPU package and core power: a udev rule makes the RAPL `energy_uj`
      counters world-readable so the CPU power draw widget can show live watts.
      RAPL readability is the PLATYPUS power side channel, which lets a local
      process infer data from fine-grained energy readings; leave this off on
      machines shared with untrusted users
    '';

    cacheCounters.enable = lib.mkEnableOption ''
      counting L3 lookups and misses per AMD chiplet: loads `amd_uncore` and sets
      `kernel.perf_event_paranoid` to 0, which lets every local user count
      CPU-wide hardware events, so the CPU hover card can show each chiplet's L3
      hit rate
    '';

    x3dPreferenceSwitching.enable = lib.mkEnableOption ''
      switching the X3D scheduling preference (cache or frequency) from the bar:
      a udev rule and a tmpfiles rule make `amd_x3d_mode` writable by the wheel
      group. The setting is a scheduler hint the kernel driver validates, accepts
      only `cache` or `frequency`, and resets at reboot; the rules match no device
      on CPUs without the amd_x3d_vcache driver
    '';

    secretMemoryInspection.enable = lib.mkEnableOption ''
      naming the apps that stop hibernation by holding secret memory: installs a
      helper with `cap_sys_ptrace` that reads `/proc/*/maps` and prints the PIDs
      mapping `memfd_secret` memory. The capability is on that one helper rather
      than the bar, and it takes no arguments. Any local user can run it and learn
      which PIDs hold secret memory, though never the contents
    '';

    containerControl.enable = lib.mkEnableOption ''
      starting, stopping and restarting containers and microVMs from the bar.
      Creates the group named by `groups.containerControl`; a polkit rule grants
      its members exactly those verbs on `container@*.service`,
      `systemd-nspawn@*.service`, `microvm@*.service` and
      `waydroid-container.service`, without a password prompt, and nothing else.
      Any process running as a member can use it
    '';

    hibernateDelayControl.enable = lib.mkEnableOption ''
      setting systemd's `HibernateDelaySec` from the bar. Creates the group named
      by `groups.hibernateDelayControl`; a polkit rule lets its members start only
      `sottomano-hibernate-delay@<seconds>.service`, without a password prompt.
      The unit accepts whole seconds within the bounds sottomano allows and writes
      a sleep.conf.d drop-in that overrides
      `systemd.sleep.settings.Sleep.HibernateDelaySec`
    '';

    tailnetPolicyToken = {
      enable = lib.mkEnableOption ''
        minting a short-lived Tailscale API token from an OAuth client every 30
        minutes, so the bar can read the tailnet policy file without the desktop
        user holding the OAuth secret. The token lands in `tailnetPolicyToken.path`,
        readable by the group named by `groups.tailnetPolicyReaders`. Give the
        OAuth client only the `policy_file:read` scope
      '';

      oauthClientEnvironmentFile = lib.mkOption {
        type = lib.types.str;
        example = "/run/agenix/tailscale-policy-reader-oauth-client";
        description = ''
          Path to a systemd environment file with `TAILSCALE_OAUTH_CLIENT_ID=` and
          `TAILSCALE_OAUTH_CLIENT_SECRET=`. Pass a runtime path, never a Nix path,
          which would copy the secret into the store.
        '';
      };

      timerWantedBy = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "timers.target" ];
        example = [ "network-online.target" ];
        description = ''
          Units that start the minting timer, which also stops when they stop. The
          timer mints once each time it starts and then every 30 minutes.
        '';
      };

      path = lib.mkOption {
        type = lib.types.str;
        readOnly = true;
        default = tailnetPolicyTokenPath;
        description = "Where the minted token is written.";
      };

      mintCommand = lib.mkOption {
        type = lib.types.str;
        readOnly = true;
        default = mintTailnetPolicyTokenCommand;
        description = ''
          The exact command line of the minting service, for firewalls such as
          OpenSnitch that can match on `process.command`.
        '';
      };
    };

    groups = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      readOnly = true;
      default = controlGroupNames;
      description = ''
        Names of the groups this module creates, for `users.users.<name>.extraGroups`.
      '';
    };
  };

  config = lib.mkIf sottomanoConfig.enable (
    lib.mkMerge [
      {
        environment.systemPackages = [ sottomanoConfig.package ];
        systemd.packages = [ sottomanoConfig.package ];
        systemd.user.services.sottomano.wantedBy = lib.mkIf sottomanoConfig.systemd.enable [
          sottomanoConfig.systemd.target
        ];
        boot.kernelModules = [ "drivetemp" ];
        warnings =
          let
            enabledCompositors = lib.filter (compositor: config.programs.${compositor}.enable) [
              "hyprland"
              "niri"
              "sway"
            ];
            servedCompositors = lib.intersectLists enabledCompositors sottomanoConfig.package.compositors;
          in
          lib.optional (servedCompositors == [ ]) ''
            programs.sottomano is enabled, but none of programs.niri, programs.sway and
            programs.hyprland is enabled with a compositor that programs.sottomano.package
            supports (${lib.concatStringsSep ", " sottomanoConfig.package.compositors}). The bar
            only runs inside one of these compositors. Ignore this warning if you enable
            the compositor outside NixOS, for example through home-manager.
          '';
      }

      (lib.mkIf sottomanoConfig.shellIntegration.enable (
        let
          shellHook = shellName: "${sottomanoConfig.package}/share/sottomanoctl/hooks/sottomano.${shellName}";
        in
        {
          programs.bash.interactiveShellInit = "source ${shellHook "bash"}";
          programs.zsh.interactiveShellInit = lib.mkIf config.programs.zsh.enable "source ${shellHook "zsh"}";
          programs.fish.interactiveShellInit = lib.mkIf config.programs.fish.enable "source ${shellHook "fish"}";
        }
      ))

      (lib.mkIf sottomanoConfig.firefoxIntegration.enable {
        programs.firefox = {
          nativeMessagingHosts.packages = [ sottomanoConfig.package ];
          policies.ExtensionSettings."browser-pages@sottomano.work" = {
            installation_mode = "force_installed";
            install_url = "https://addons.mozilla.org/firefox/downloads/latest/browser-pages@sottomano.work/latest.xpi";
            private_browsing = true;
          };
        };
      })

      (lib.mkIf (config.programs.sway.enable && lib.elem "sway" sottomanoConfig.package.compositors) {
        environment.etc."sway/config.d/sottomano.conf".source =
          "${sottomanoConfig.package}/share/sottomano/include/sway.include";
      })

      (lib.mkIf sottomanoConfig.containerControl.enable {
        users.groups.${controlGroupNames.containerControl} = { };
        security.polkit.enable = true;
        environment.systemPackages = [
          (systemFiles "container-control" controlGroupNames.containerControl)
        ];
      })

      (lib.mkIf sottomanoConfig.hibernateDelayControl.enable {
        users.groups.${controlGroupNames.hibernateDelayControl} = { };
        security.polkit.enable = true;
        systemd.packages = [ (systemFiles "hibernate-delay" controlGroupNames.hibernateDelayControl) ];
        environment.systemPackages = [
          (systemFiles "hibernate-delay" controlGroupNames.hibernateDelayControl)
        ];
      })

      (lib.mkIf sottomanoConfig.tailnetPolicyToken.enable {
        users.groups.${controlGroupNames.tailnetPolicyReaders} = { };
        users.users.${tailnetPolicyTokenServiceName} = {
          isSystemUser = true;
          group = controlGroupNames.tailnetPolicyReaders;
        };

        systemd.services.${tailnetPolicyTokenServiceName} = {
          description = "Mint a read-only Tailscale policy token for sottomano";
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = mintTailnetPolicyTokenCommand;
            LoadCredential = "${oauthClientCredentialName}:${sottomanoConfig.tailnetPolicyToken.oauthClientEnvironmentFile}";
            User = tailnetPolicyTokenServiceName;
            Group = controlGroupNames.tailnetPolicyReaders;
            RuntimeDirectory = tailnetPolicyRuntimeDirectory;
            RuntimeDirectoryMode = "0750";
            RuntimeDirectoryPreserve = true;
            UMask = "0027";
            Restart = "on-failure";
            RestartSec = "30s";
            TimeoutStartSec = "2min";
            ProtectSystem = "strict";
            ProtectHome = "read-only";
            PrivateTmp = true;
            RemoveIPC = true;
            NoNewPrivileges = true;
            RestrictSUIDSGID = true;
            LockPersonality = true;
            PrivateDevices = true;
            ProcSubset = "pid";
            ProtectClock = true;
            ProtectControlGroups = true;
            ProtectHostname = true;
            ProtectKernelLogs = true;
            ProtectKernelModules = true;
            ProtectKernelTunables = true;
            ProtectProc = "invisible";
            RestrictAddressFamilies = [
              "AF_UNIX"
              "AF_INET"
              "AF_INET6"
            ];
            RestrictNamespaces = true;
            RestrictRealtime = true;
            SystemCallArchitectures = "native";
            SystemCallFilter = [
              "@system-service"
              "~@privileged @resources"
            ];
          };
        };

        systemd.timers.${tailnetPolicyTokenServiceName} = {
          wantedBy = sottomanoConfig.tailnetPolicyToken.timerWantedBy;
          partOf = sottomanoConfig.tailnetPolicyToken.timerWantedBy;
          timerConfig = {
            OnActiveSec = "0";
            OnUnitActiveSec = "30min";
          };
        };
      })

      (lib.mkIf sottomanoConfig.secretMemoryInspection.enable {
        security.wrappers.sottomano-secret-memory-holders = {
          source = "${sottomanoConfig.package}/bin/sottomano-secret-memory-holders";
          owner = "root";
          group = "root";
          capabilities = "cap_sys_ptrace+ep";
        };
      })

      (lib.mkIf sottomanoConfig.cpuPowerReading.enable {
        services.udev.packages = [ (systemFiles "rapl" "root") ];
      })

      (lib.mkIf sottomanoConfig.cacheCounters.enable {
        boot.kernelModules = [ "amd_uncore" ];
        boot.kernel.sysctl."kernel.perf_event_paranoid" = lib.mkDefault 0;
      })

      (lib.mkIf sottomanoConfig.x3dPreferenceSwitching.enable {
        services.udev.packages = [ (systemFiles "x3d-preference" "wheel") ];
        systemd.tmpfiles.packages = [ (systemFiles "x3d-preference" "wheel") ];
      })
    ]
  );

  meta.maintainers = with lib.maintainers; [ wvhulle ];
}
