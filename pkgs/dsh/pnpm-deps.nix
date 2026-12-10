{
  lib,
  stdenv,
  fetchPnpmDeps,
  src,
  version,
}:

let
  hashes = {
    x86_64 = "sha256-DAhLDKA85kb9bby+Qdh0WZpgRqfaG9W0VxlRABAmJI4=";
    aarch64 = "sha256-DAhLDKA85kb9bby+Qdh0WZpgRqfaG9W0VxlRABAmJI4=";
  };

  mkDeps =
    { arch, hash }:
    fetchPnpmDeps (
      {
        pname = "deepseek-harness";
        inherit version src;
        fetcherVersion = 4;
        inherit hash;
      }
      // lib.optionalAttrs (arch == "aarch64") {
        # Pin the linux/arm64 prebuilds; the default resolution follows the
        # build host and would make the arm64 FOD host-dependent.
        prePnpmInstall = ''
          cat >> pnpm-workspace.yaml <<'DSH_ARCHES'
          supportedArchitectures:
            os: [linux]
            cpu: [arm64]
            libc: [glibc]
          DSH_ARCHES
        '';
      }
    );

  arch = if stdenv.hostPlatform.isAarch64 then "aarch64" else "x86_64";
in
{
  native = mkDeps {
    inherit arch;
    hash = hashes.${arch};
  };

  # Empty-hash probes: building one prints the real hash, and the fetch itself
  # is architecture-independent.
  probe = {
    x86_64 = mkDeps {
      arch = "x86_64";
      hash = "";
    };
    aarch64 = mkDeps {
      arch = "aarch64";
      hash = "";
    };
  };

  # Real FODs for both architectures; the updater verifies the non-host one
  # without needing a runner for it.
  cross = {
    x86_64 = mkDeps {
      arch = "x86_64";
      hash = hashes.x86_64;
    };
    aarch64 = mkDeps {
      arch = "aarch64";
      hash = hashes.aarch64;
    };
  };
}
