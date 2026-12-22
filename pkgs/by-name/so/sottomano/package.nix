{
  lib,
  rustPlatform,
  fetchFromGitea,
  fetchFromGitHub,
  pkg-config,
  makeBinaryWrapper,
  autoAddDriverRunpath,
  systemd,
  pipewire,
  openssl,
  libvirt,
  sqlite,
  wayland,
  libxkbcommon,
  libGL,
  vulkan-loader,
  glib,
  gsettings-desktop-schemas,
  dconf,
  kdePackages,
  sound-theme-freedesktop,
  fontconfig,
  iproute2,
  wireplumber,
  wireguard-tools,
  xdg-utils,
  wl-clipboard,
  nixosTests,
  withLibvirt ? false,
  compositors ? [
    "hyprland"
    "niri"
    "sway"
  ],
  nix-update-script,
}:

let
  phosphorIcons = fetchFromGitHub {
    owner = "phosphor-icons";
    repo = "core";
    rev = "2b75f3ad12b420c9504ef05df8d2564a28f8500e";
    hash = "sha256-aasAz4rTllySAxSvYORu+jIKqbqPIFCDM6s8pkNiW2o=";
  };

  simpleIcons = fetchFromGitHub {
    owner = "simple-icons";
    repo = "simple-icons";
    tag = "16.35.0";
    hash = "sha256-RTQ3d3deMJQ8ToZVtoIT9jG47S32yp2ZDu/8BjMN5dg=";
  };

  weatherIcons = fetchFromGitHub {
    owner = "erikflowers";
    repo = "weather-icons";
    tag = "2.0.12";
    hash = "sha256-0ZFH2awUo4BkTpK1OsWZ4YKczJHo+HHM6ezGBJAmT+U=";
  };

  dlopenedLibraries = [
    wayland
    libxkbcommon
    libGL
    vulkan-loader
  ];

  runtimeCommandPackages = [
    fontconfig
    iproute2
    wireplumber
    pipewire
    wireguard-tools
    xdg-utils
    wl-clipboard
    systemd
  ];

  supportedCompositors = [
    "hyprland"
    "niri"
    "sway"
  ];

  unsupportedCompositors = lib.subtractLists supportedCompositors compositors;
in
assert lib.assertMsg (compositors != [ ] && unsupportedCompositors == [ ])
  "sottomano: compositors must be a non-empty subset of ${lib.concatStringsSep ", " supportedCompositors}";
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "sottomano";
  version = "0.2.2";

  src = fetchFromGitea {
    domain = "codeberg.org";
    owner = "wvhulle";
    repo = "sottomano";
    tag = "v${finalAttrs.version}";
    hash = lib.fakeHash;
  };

  cargoHash = "sha256-w5XiaR0kt4Ap7EQ71xMaVPRhmYPhwSgezB/x3+iOWQc=";

  cargoBuildFlags = [
    "--package"
    "sottomano"
    "--package"
    "sottomano-ctl"
  ];
  cargoTestFlags = finalAttrs.cargoBuildFlags;

  buildNoDefaultFeatures = true;
  buildFeatures =
    map (compositor: "sottomano/${compositor}") compositors
    ++ lib.optional withLibvirt "sottomano/libvirt-domains";

  env = {
    PHOSPHOR_SVG = "${phosphorIcons}/assets";
    SIMPLE_ICONS_SVG = "${simpleIcons}/icons";
    WEATHER_ICONS_SVG = "${weatherIcons}/svg";
  };

  nativeBuildInputs = [
    pkg-config
    rustPlatform.bindgenHook
    makeBinaryWrapper
    autoAddDriverRunpath
  ];

  buildInputs =
    dlopenedLibraries
    ++ [
      systemd
      pipewire
      openssl
      sqlite
    ]
    ++ lib.optional withLibvirt libvirt;

  postInstall = ''
    mkdir -p $out/libexec
    mv $out/bin/sottomano $out/libexec/sottomano
    makeWrapper $out/libexec/sottomano $out/bin/sottomano \
      --set-default MALLOC_ARENA_MAX 2 \
      --set-default GLIBC_TUNABLES glibc.malloc.mmap_threshold=131072:glibc.malloc.trim_threshold=131072 \
      --prefix PATH : ${lib.makeBinPath [ glib.bin ]} \
      --suffix PATH : ${lib.makeBinPath runtimeCommandPackages} \
      --prefix XDG_DATA_DIRS : ${glib.getSchemaDataDirPath gsettings-desktop-schemas} \
      --prefix XDG_DATA_DIRS : ${
        lib.makeSearchPath "share" [
          kdePackages.ocean-sound-theme
          sound-theme-freedesktop
        ]
      } \
      --prefix GIO_EXTRA_MODULES : ${dconf.lib}/lib/gio/modules

    mkdir -p $out/share/sottomanoctl/hooks
    for hook in ctl/hooks/sottomano.*; do
      substitute "$hook" "$out/share/sottomanoctl/hooks/$(basename "$hook")" \
        --replace-fail "sottomanoctl shell" "$out/bin/sottomanoctl shell"
    done

    mkdir -p $out/lib/mozilla/native-messaging-hosts
    substitute ctl/native-messaging/work.sottomano.browser_pages.json \
      $out/lib/mozilla/native-messaging-hosts/work.sottomano.browser_pages.json \
      --replace-fail '"sottomano-browser-host"' "\"$out/bin/sottomano-browser-host\""
  '';

  postFixup = ''
    patchelf --add-rpath ${lib.makeLibraryPath dlopenedLibraries} $out/libexec/sottomano

    mkdir -p $out/share/sottomano/include $out/lib/systemd/user
    for compositor in ${lib.escapeShellArgs compositors}; do
      $out/libexec/sottomano include-snippet "$compositor" > "$out/share/sottomano/include/$compositor.include"
    done
    $out/libexec/sottomano user-unit --executable $out/bin/sottomano > $out/lib/systemd/user/sottomano.service
  '';

  passthru = {
    inherit compositors;
    tests.nixos = nixosTests.sottomano;
    updateScript = nix-update-script { };
  };

  meta = {
    description = "Panels, workspace sidebar and notification toasts for niri, sway and Hyprland";
    homepage = "https://sottomano.work";
    changelog = "https://codeberg.org/wvhulle/sottomano/src/tag/v${finalAttrs.version}/CHANGELOG.md";
    license = lib.licenses.gpl3Plus;
    maintainers = with lib.maintainers; [ wvhulle ];
    mainProgram = "sottomano";
    platforms = lib.platforms.linux;
  };
})
