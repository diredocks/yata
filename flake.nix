{
  description = "Yet Another Todo App";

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
      linuxBuildInputs = with pkgs; [
        # flutter_secure_storage (flutter_secure_storage_linux)
        libsecret
        json-glib

        # drift / sqlite3
        sqlite

        # webview_all (webview_all_linux)
        webkitgtk_4_1
        libsoup_3
        glib-networking

        # file_picker (file_selector_linux / GTK dialogs)
        gsettings-desktop-schemas

        # audioplayers (audioplayers_linux)
        gst_all_1.gstreamer
        gst_all_1.gstreamer.dev
        gst_all_1.gst-plugins-base
        gst_all_1.gst-plugins-base.dev
        gst_all_1.gst-plugins-good
        gst_all_1.gst-plugins-ugly

        # Transitive pkg-config / link dependencies for gstreamer & webkitgtk_4_1
        libunwind
        orc
        libsysprof-capture
        pcre2.dev
        elfutils.dev
        zstd.dev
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

      # Use nixpkgs' sqlite & sqlcipher instead of nixpkgs' version-pinned GitHub binary hashes,
      # so future sqlite3 pub upgrades don't require updating sha256 hashes in flake.nix.
      sqlite3Builder = {
        version,
        src,
        ...
      }:
        pkgs.stdenv.mkDerivation (finalAttrs: {
          pname = "sqlite3";
          inherit version src;
          inherit (src) passthru;

          setupHook = pkgs.writeScript "${finalAttrs.pname}-setup-hook" ''
            sqliteFixupHook() {
              runtimeDependencies+=('${pkgs.lib.getLib pkgs.sqlite}')
              runtimeDependencies+=('${pkgs.lib.getLib pkgs.sqlcipher}')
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

      androidSdk =
        (pkgs.androidenv.composeAndroidPackages {
          # Each plugin's compileSdk must exist in the read-only Nix store:
          # 34: open_file_android, 35: home_widget / jni, 36: Flutter default, 37.0: app / flutter_local_notifications
          platformVersions = ["34" "35" "36" "37.0"];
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

        customSourceBuilders.sqlite3 = sqlite3Builder;

        buildInputs = linuxBuildInputs;

        preBuild = ''
          mkdir -p assets/editor
          cp -r ${editorWeb}/* assets/editor/
        '';

        extraWrapProgramArgs = with pkgs;
          builtins.concatStringsSep " " [
            "--prefix GIO_EXTRA_MODULES : ${glib-networking}/lib/gio/modules"
            "--prefix XDG_DATA_DIRS : ${gsettings-desktop-schemas}/share/gsettings-schemas/${gsettings-desktop-schemas.name}:${gtk3}/share/gsettings-schemas/${gtk3.name}"
            "--prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [sqlite]}"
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
            jdk
            androidSdk
          ]
          ++ (with pkgs; [
            flutter
            android-tools
            git
            pkg-config
            nodejs # editor_web/ Vite build
          ])
          ++ linuxBuildInputs;

        JAVA_HOME = "${jdk}";
        ANDROID_HOME = sdkPath;
        ANDROID_SDK_ROOT = sdkPath;

        shellHook = with pkgs; ''
          export PATH="$ANDROID_HOME/platform-tools:$PATH"
          export GIO_EXTRA_MODULES="${glib-networking}/lib/gio/modules''${GIO_EXTRA_MODULES:+:$GIO_EXTRA_MODULES}"
          export XDG_DATA_DIRS="${gsettings-desktop-schemas}/share/gsettings-schemas/${gsettings-desktop-schemas.name}:${gtk3}/share/gsettings-schemas/${gtk3.name}''${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}"
          export LD_LIBRARY_PATH="${lib.makeLibraryPath [sqlite]}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
        '';
      };
    });
}
