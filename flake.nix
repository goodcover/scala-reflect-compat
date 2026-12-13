{
  description = "Development environment for Goodcover's scala-reflect Scala 3.8+/3.9 compatibility shim";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachSystem [ "aarch64-darwin" "aarch64-linux" "x86_64-linux" ] (system:
      let
        pkgs = import nixpkgs { inherit system; };
        jdk = pkgs.jdk17;
      in {
        devShells.default = pkgs.mkShellNoCC {
          packages = [
            jdk
            pkgs.git
            pkgs.gnupatch
            pkgs.python3
            (pkgs.coursier.override { jre = jdk; })
          ];
          JAVA_HOME = "${jdk}";
        };
      });
}
