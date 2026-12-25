let
  lib = import ./lib.nix;
  version = "1.0";
  greeter = callPackage ./pkgs/greeter { };
  callPackage = path: args: import path args;
in
{
  inherit greeter;
  name = lib.mkName "shop" version;
  banner = lib.shout "hello";
}
