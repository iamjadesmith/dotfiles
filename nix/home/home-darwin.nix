{
  config,
  homeDirectory,
  lib,
  meta,
  pkgs,
  user,
  ...
}:

let
  dotfilesDirectory = "${homeDirectory}/.dotfiles";
  darwinSkills = lib.attrNames (
    lib.filterAttrs (_name: type: type == "directory") (
      builtins.readDir ../../.config/opencode/skills-darwin
    )
  );
in
{
  imports = [
    (import ./home.nix {
      inherit
        config
        pkgs
        lib
        meta
        user
        homeDirectory
        ;
      enableNeovim = false;
    })
  ]
  # Only the always-on mini bridges the iCloud vault to mjolnir.
  ++ lib.optional (meta.name == "mini") ./syncthing.nix;

  programs.ghostty = import ./ghostty.nix { inherit meta pkgs; };

  # On macOS the vault syncs through iCloud instead of ~/obsidian.
  programs.zsh.shellAliases.obs = lib.mkForce ''cd "$HOME/Library/Mobile Documents/iCloud~md~obsidian/Documents/Obsidian" && nvim Todo.md'';

  programs.zsh.initContent = lib.mkBefore ''
    # Cache brew shellenv so Homebrew tools are available without slowing every shell startup.
    if [[ -f "/opt/homebrew/bin/brew" ]]; then
      BREW_CACHE="$HOME/.cache/brew-shellenv.zsh"
      if [[ ! -f "$BREW_CACHE" ]] || [[ "/opt/homebrew/bin/brew" -nt "$BREW_CACHE" ]]; then
        /opt/homebrew/bin/brew shellenv > "$BREW_CACHE"
      fi
      source "$BREW_CACHE"

      LIBPQ_BIN="$HOMEBREW_PREFIX/opt/libpq/bin"
      if [[ -d "$LIBPQ_BIN" ]] && [[ ":$PATH:" != *":$LIBPQ_BIN:"* ]]; then
        export PATH="$LIBPQ_BIN:$PATH"
      fi
    fi

    if [[ -d "$HOME/Library/Python" ]]; then
      export PATH="$PATH:$HOME/Library/Python/3.9/bin"
    fi
  '';

  home.file = {
    ".hammerspoon/init.lua" = {
      source = config.lib.file.mkOutOfStoreSymlink "${dotfilesDirectory}/.hammerspoon/init.lua";
      force = true;
    };
  }
  # Darwin-specific skill variants replace the shared skill of the same name
  # for Claude Code and Codex; OpenCode still reads the shared directory.
  // lib.listToAttrs (
    lib.concatMap
      (
        directory:
        map (name: {
          name = "${directory}/${name}";
          value.source = lib.mkForce (
            config.lib.file.mkOutOfStoreSymlink "${dotfilesDirectory}/.config/opencode/skills-darwin/${name}"
          );
        }) darwinSkills
      )
      [
        ".claude/skills"
        ".agents/skills"
      ]
  );
}
