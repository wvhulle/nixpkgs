{ lib, pkgs, ... }:
{
  name = "sottomano";
  meta.maintainers = with lib.maintainers; [ wvhulle ];

  enableOCR = true;

  nodes.machine =
    { config, ... }:
    let
      readableBarConfig = pkgs.writeText "sottomano.toml" ''
        [theme.palette]
        background = "#ffffff"
        background_weak = "#f0f0f0"
        background_strong = "#d0d0d0"
        text = "#000000"
        secondary = "#000000"
        primary = "#000000"

        [theme.font]
        text_size = "28px"

        [desktop_panels]
        height = "48px"
      '';
      swayConfig = pkgs.writeText "sway.conf" ''
        output Virtual-1 resolution 1280x800
        output * bg #202020 solid_color
        include /etc/sway/config.d/*
        exec ${pkgs.dbus}/bin/dbus-update-activation-environment --systemd WAYLAND_DISPLAY SWAYSOCK XDG_CURRENT_DESKTOP && systemctl --user start sway-test-session.target
      '';
    in
    {
      programs.sottomano = {
        enable = true;
        hibernateDelayControl.enable = true;
        cpuPowerReading.enable = true;
        firefoxIntegration.enable = true;
      };

      programs.firefox.enable = true;

      programs.sway.enable = true;

      users.users = {
        alice = {
          isNormalUser = true;
          uid = 1000;
          extraGroups = [ config.programs.sottomano.groups.hibernateDelayControl ];
        };
        bob.isNormalUser = true;
      };

      systemd.tmpfiles.rules = [
        "d /home/alice/.config 0755 alice users -"
        "L+ /home/alice/.config/sottomano.toml - - - - ${readableBarConfig}"
      ];

      systemd.user.targets.sway-test-session = {
        bindsTo = [ "graphical-session.target" ];
        wants = [ "graphical-session.target" ];
        after = [ "graphical-session-pre.target" ];
      };

      environment.sessionVariables = {
        SWAYSOCK = "/tmp/sway-ipc.sock";
        WLR_RENDERER = "pixman";
        WLR_LIBINPUT_NO_DEVICES = "1";
        XDG_CURRENT_DESKTOP = "sway";
      };

      services.greetd = {
        enable = true;
        settings = {
          default_session.command = "sway --config ${swayConfig}";
          initial_session = {
            command = "sway --config ${swayConfig}";
            user = "alice";
          };
        };
      };

      hardware.graphics.enable = true;

      fonts.packages = [ pkgs.dejavu_fonts ];

      environment.systemPackages = [ pkgs.adwaita-icon-theme ];

      virtualisation = {
        memorySize = 4096;
        cores = 4;
        qemu.options = [
          "-vga none"
          "-device virtio-gpu-pci,xres=1280,yres=800"
        ];
      };
    };

  testScript = ''
    import time

    drop_in = "/etc/systemd/sleep.conf.d/50-sottomano.conf"


    def as_alice(command):
        return (
            "runuser -u alice -- env XDG_RUNTIME_DIR=/run/user/1000 "
            f"DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus {command}"
        )


    def start_hibernate_delay_as(user_name, instance_name):
        return f"su {user_name} -c 'systemctl start sottomano-hibernate-delay@{instance_name}.service'"


    machine.wait_for_unit("multi-user.target")

    with subtest("the bar starts in the sway session and stays up"):
        machine.wait_until_succeeds(as_alice("systemctl --user is-active graphical-session.target"), timeout=120)
        machine.wait_until_succeeds(as_alice("systemctl --user is-active sottomano.service"), timeout=60)
        time.sleep(10)
        machine.succeed(as_alice("systemctl --user is-active sottomano.service"))

    with subtest("the panel shows the clock"):
        machine.wait_for_text("[0-9]{2}:[0-9]{2}", timeout=60)
        machine.screenshot("panel")

    with subtest("only members of the hibernate delay group set an accepted delay"):
        machine.succeed(start_hibernate_delay_as("alice", "3600"))
        machine.succeed(f"grep -Fx 'HibernateDelaySec=3600s' {drop_in}")
        machine.succeed("systemd-analyze cat-config systemd/sleep.conf | grep -Fx 'HibernateDelaySec=3600s'")
        machine.fail(start_hibernate_delay_as("alice", "0600"))
        machine.fail(start_hibernate_delay_as("alice", "abc"))
        machine.fail(start_hibernate_delay_as("alice", "999999"))
        machine.fail(start_hibernate_delay_as("bob", "1800"))
        machine.succeed(f"grep -Fx 'HibernateDelaySec=3600s' {drop_in}")

    with subtest("sway includes the bar's snippet"):
        machine.succeed("grep -F 'sottomano/sway.conf' /etc/sway/config.d/sottomano.conf")

    with subtest("Firefox installs the extension and finds its native host"):
        machine.succeed("grep -F 'browser-pages@sottomano.work' /etc/firefox/policies/policies.json")
        machine.succeed("test -e \"$(dirname \"$(readlink -f \"$(command -v firefox)\")\")/../lib/mozilla/native-messaging-hosts/work.sottomano.browser_pages.json\"")

    with subtest("the RAPL udev rule is installed"):
        machine.succeed("grep -rl energy_uj /etc/udev/rules.d")
  '';
}
