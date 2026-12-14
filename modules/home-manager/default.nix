{
  ai = import ./ai;
  audio = import ./audio.nix;
  onDemand = import ./on-demand.nix;
  programs = import ./programs;
  core = import ./core;
  user = import ./user;
  purpose = import ./purpose;
  security = import ./security;
}
