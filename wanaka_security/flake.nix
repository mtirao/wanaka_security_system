{
    inputs = {
        ihp.url = "github:digitallyinduced/ihp/v1.6";
        nixpkgs.follows = "ihp/nixpkgs";
        nixpkgs-nixos.follows = "ihp/nixpkgs-nixos";
        flake-parts.follows = "ihp/flake-parts";
        devenv.follows = "ihp/devenv";
        systems.follows = "ihp/systems";
        devenv-root = {
            url = "file+file:///dev/null";
            flake = false;
        };
    };

    outputs = inputs@{ self, nixpkgs, nixpkgs-nixos, ihp, flake-parts, systems, ... }:
        flake-parts.lib.mkFlake { inherit inputs; } {

            systems = import systems;
            imports = [ ihp.flakeModules.default ];

            perSystem = { pkgs, ... }: {
                ihp = {
                    appName = "wanaka-security";
                    enable = true;
                    projectPath = ./.;
                    packages = with pkgs; [
                        mosquitto
                    ];
                    haskellPackages = p: with p; [
                        p.ihp
                        p.ihp-typed-sql
                        base
                        wai
                        wai-extra
                        http-types
                        text
                        bytestring
                        base64-bytestring
                        aeson
                        time
                        uuid
                        jose-jwt
                        net-mqtt
                        network-uri
                    ];
                    devHaskellPackages = p: with p; [
                        cabal-install
                        hlint
                        hspec
                        ihp-hspec
                    ];

                    # Keep memory footprint reasonable (important for Raspberry Pi targets)
                    # withHoogle = false;
                    relationSupport = false;
                };

                devenv.shells.default = {
                    processes = {
                        # Local Mosquitto broker can also be started here if desired:
                        # mosquitto.exec = "mosquitto -v";
                    };
                };
            };

            flake.nixosConfigurations."production" = import ./Config/nix/hosts/production/host.nix { inherit inputs; };
        };

    nixConfig = {
        extra-substituters = [
            "https://devenv.cachix.org"
            "https://cachix.cachix.org"
            "https://digitallyinduced.cachix.org"
            "https://cache.digitallyinduced.com/public"
        ];
        extra-trusted-public-keys = [
            "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
            "cachix.cachix.org-1:eWNHQldwUO7G2VkjpnjDbWwy4KQ/HNxht7H4SSoMckM="
            "digitallyinduced.cachix.org-1:y+wQvrnxQ+PdEsCt91rmvv39qRCYzEgGQaldK26hCKE="
            "public:kR6JCoqAIMaO4s+EdDGh+jsHEHnoLq4ZLJPMCo0hcIQ="
        ];
    };
}
