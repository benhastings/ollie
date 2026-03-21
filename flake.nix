{
  description = "Observability stack Helm chart suite — dev shell";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
      in {
        devShells.default = pkgs.mkShell {
          packages = with pkgs; [
            # Helm chart tooling
            kubernetes-helm
            kubeconform

            # Formatting / linting
            nodejs_20   # provides npm + npx for prettier (package.json manages the version)
            yamllint

            # Kubernetes helpers
            kubectl
          ];

          shellHook = ''
            echo "helm:         $(helm version --short)"
            echo "kubeconform:  $(kubeconform -v)"
            echo "node:         $(node --version)"
            echo "yamllint:     $(yamllint --version)"
          '';
        };
      });
}
