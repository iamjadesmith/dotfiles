{
  lib,
  meta ? { },
  pkgs,
  ...
}:

let
  isServer = meta.server or false;

  commonPackages = with pkgs; [
    R
    age
    basedpyright
    claude-code
    codex
    fd
    fluxcd
    git
    kubectl
    lazygit
    lemminx
    lua5_1
    lua-language-server
    neovim
    nil
    nixfmt
    nodejs
    opencode
    pandoc
    ripgrep
    ruff
    rustup
    sops
    starship
    stylua
    tmux
    tree
    vscode-json-languageserver
    yaml-language-server
    zoxide
  ];

  linuxPackages = with pkgs; [
    bash
    cargo
    fzf
    gcc
    # Lets Ghostty sessions over SSH use TERM=xterm-ghostty.
    ghostty.terminfo
    gnumake
    helm
    jq
    luajitPackages.luarocks-nix
    postgresql_18
    python3
    stow
    tree-sitter
    unzip
    wget
    zsh
  ];

  linuxServerPackages = with pkgs; [
    cifs-utils
    nfs-utils
    samba
  ];

  darwinPackages = with pkgs; [
    ansible
    black
    ffmpeg-headless
    luajitPackages.luarocks
    mkalias
    poppler-utils
    rbw
    ruby
    rust-analyzer
    speedtest-cli
    yubikey-manager
  ];
in
{
  nixpkgs.config.permittedInsecurePackages = [
    "electron-39.8.10"
  ];

  environment.systemPackages =
    commonPackages
    ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux linuxPackages
    ++ lib.optionals (pkgs.stdenv.hostPlatform.isLinux && isServer) linuxServerPackages
    ++ lib.optional (builtins.elem (meta.hostname or meta.name or "") [
      "hermes"
      "mjolnir"
      "mini"
    ]) pkgs.antigravity-cli
    ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin darwinPackages;
}
