{
  description = "Dev shell for building the Goodix 27c6:533c fingerprint stack";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
    in
    {
      # Tooling only. Artifacts are built in per-distro podman containers (see
      # build.sh) so they link against the host's glibc, not the Nix store.
      # podman itself is taken from the host: rootless podman needs the host's
      # setuid newuidmap/newgidmap helpers.
      devShells.${system}.default = pkgs.mkShell {
        packages = with pkgs; [
          git
          curl
          coreutils
          findutils
          gnugrep
          shellcheck
          shfmt
        ];
      };
    };
}
