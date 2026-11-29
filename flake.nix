{
  description = "YATA - Yet Another Todo App";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = {
    self,
    nixpkgs,
    flake-utils,
  }:
    flake-utils.lib.eachSystem ["x86_64-linux" "aarch64-linux"] (system: let
      pkgs = import nixpkgs {
        inherit system;
        config = {
          android_sdk.accept_license = true;
          allowUnfree = true;
        };
      };

      # Linux native dependencies grouped by pub package
      linuxBuildInputs = [
        # flutter_secure_storage (flutter_secure_storage_linux)
        pkgs.libsecret
        pkgs.json-glib

        # drift / sqlite3
        pkgs.sqlite

        # webview_all (webview_all_linux)
        pkgs.webkitgtk_4_1
        pkgs.libsoup_3
        pkgs.glib-networking

        # file_picker (file_selector_linux / GTK dialogs)
        pkgs.gsettings-desktop-schemas

        # audioplayers (audioplayers_linux)
        pkgs.gst_all_1.gstreamer
        pkgs.gst_all_1.gstreamer.dev
        pkgs.gst_all_1.gst-plugins-base
        pkgs.gst_all_1.gst-plugins-base.dev
        pkgs.gst_all_1.gst-plugins-good
        pkgs.gst_all_1.gst-plugins-ugly

        # Transitive pkg-config / link dependencies for gstreamer & webkitgtk_4_1
        pkgs.libunwind
        pkgs.orc
        pkgs.libsysprof-capture
        pkgs.pcre2.dev
        pkgs.elfutils.dev
        pkgs.zstd.dev
      ];

      # Rich-text note editor frontend (editor_web/ -> assets/editor/index.html)
      editorWeb = pkgs.buildNpmPackage {
        pname = "yata-note-editor";
        version = "1.0.0";
        src = ./editor_web;
        npmDeps = pkgs.importNpmLock {
          npmRoot = ./editor_web;
        };
        npmConfigHook = pkgs.importNpmLock.npmConfigHook;

        # vite.config.ts outputs to ../assets/editor
        installPhase = ''
          runHook preInstall
          mkdir -p $out
          cp -r ../assets/editor/* $out/
          runHook postInstall
        '';
      };

      androidSdk =
        (pkgs.androidenv.composeAndroidPackages {
          # android/app/build.gradle.kts uses compileSdk = 37; keep 36 for Flutter's default toolchain checks.
          platformVersions = ["36" "37.0"];
          buildToolsVersions = ["36.0.0" "37.0.0"];
          platformToolsVersion = "latest";
          cmdLineToolsVersion = "latest";
          cmakeVersions = ["3.22.1"];
          ndkVersions = ["28.2.13676358"];
          includeEmulator = false;
          includeNDK = true;
        }).androidsdk;

      sdkPath = "${androidSdk}/libexec/android-sdk";
      jdk = pkgs.jdk21;
    in {
      formatter = pkgs.alejandra;

      packages.default = pkgs.flutter.buildFlutterApplication {
        pname = "yata";
        version = "1.0.0";
        src = pkgs.lib.cleanSource ./.;
        autoPubspecLock = ./pubspec.lock;

        # nixpkgs' built-in sqlite3 package-source-builder only pins hashes up to 3.7.0;
        # provide the 3.9.2 libsqlcipher hashes required by pubspec.lock.
        customSourceBuilders.sqlite3 = {
          version,
          src,
          ...
        }: let
          sqlcipherArch =
            if system == "aarch64-linux"
            then "arm64.linux"
            else "x64.linux";
          sqlcipherHash =
            {
              "3.9.2-aarch64-linux" = "sha256-J0qIEIBmr+Q/+XNKuiAl8KVZWnvI2sGiwXJZTiO/bQQ=";
              "3.9.2-x86_64-linux" = "sha256-nqFuWMFINfKJNuBPI51NolZuZ7fS8T+2y36K2rZiyYw=";
            }
            ."${version}-${system}";
          sqlcipher = pkgs.stdenv.mkDerivation {
            name = "libsqlcipher.so";
            src = pkgs.fetchurl {
              url = "https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-${version}/libsqlcipher.${sqlcipherArch}.so";
              sha256 = sqlcipherHash;
            };
            unpackPhase = ":";
            installPhase = "mkdir -p $out/lib && cp $src $out/lib/libsqlcipher.so";
          };
        in
          pkgs.stdenv.mkDerivation (finalAttrs: {
            pname = "sqlite3";
            inherit version src;
            inherit (src) passthru;

            setupHook = pkgs.writeScript "${finalAttrs.pname}-setup-hook" ''
              sqliteFixupHook() {
                runtimeDependencies+=('${pkgs.lib.getLib pkgs.sqlite}')
                runtimeDependencies+=('${pkgs.lib.getLib sqlcipher}')
              }

              preFixupHooks+=(sqliteFixupHook)
            '';

            postPatch = ''
              substituteInPlace lib/src/hook/compile/description.dart \
                --replace-fail "return fromGitHub(LibraryType.sqlite3);" "return LookupSystem('sqlite3');"

              substituteInPlace lib/src/hook/compile/description.dart \
                --replace-fail "return fromGitHub(LibraryType.sqlcipher);" "return LookupSystem('sqlcipher');"
            '';

            installPhase = ''
              runHook preInstall
              cp --recursive . "$out"
              runHook postInstall
            '';
          });

        buildInputs = linuxBuildInputs;

        preBuild = ''
          mkdir -p assets/editor
          cp -r ${editorWeb}/* assets/editor/
        '';

        extraWrapProgramArgs = builtins.concatStringsSep " " [
          "--prefix GIO_EXTRA_MODULES : ${pkgs.glib-networking}/lib/gio/modules"
          "--prefix XDG_DATA_DIRS : ${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}:${pkgs.gtk3}/share/gsettings-schemas/${pkgs.gtk3.name}"
          "--prefix LD_LIBRARY_PATH : ${pkgs.lib.makeLibraryPath [pkgs.sqlite]}"
        ];

        meta = with pkgs.lib; {
          description = "Yet Another Todo App";
          homepage = "https://github.com/diredocks/yata";
          mainProgram = "yata";
          platforms = platforms.linux;
        };
      };

      devShells.default = pkgs.mkShell {
        packages =
          [
            pkgs.flutter
            jdk
            androidSdk
            pkgs.android-tools
            pkgs.git
            pkgs.pkg-config
            pkgs.nodejs # editor_web/ Vite build
          ]
          ++ linuxBuildInputs;

        JAVA_HOME = "${jdk}";
        ANDROID_HOME = sdkPath;
        ANDROID_SDK_ROOT = sdkPath;

        shellHook = ''
          export PATH="$ANDROID_HOME/platform-tools:$PATH"
          export GIO_EXTRA_MODULES="${pkgs.glib-networking}/lib/gio/modules''${GIO_EXTRA_MODULES:+:$GIO_EXTRA_MODULES}"
          export XDG_DATA_DIRS="${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}:${pkgs.gtk3}/share/gsettings-schemas/${pkgs.gtk3.name}''${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}"
        '';
      };
    });
}
