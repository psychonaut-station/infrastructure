{
  pkgs,
  lib,
  ...
}: {
  environment.systemPackages = with pkgs; [
    fzf
    zoxide
    eza
    bat
  ];

  programs.zsh = {
    enable = true;
    enableCompletion = true;
    # oh-my-zsh runs compinit itself, with $ZSH_COMPDUMP; the global one would run first
    # and write ~/.zcompdump
    enableGlobalCompInit = false;

    # Disable the zsh-newuser-install wizard shown when ~/.zshrc doesn't exist.
    shellInit = ''
      zsh-newuser-install() { :; }
    '';

    autosuggestions = {
      enable = true;
      strategy = ["history" "completion"];
    };
    syntaxHighlighting.enable = true;

    ohMyZsh = {
      enable = true;
      theme = ""; # no theme, the prompt is set in promptInit below
      plugins = [
        "sudo" # Esc Esc: toggle sudo at the start of the command
        "extract" # `extract <file>` for any archive type
        "colored-man-pages"
        "copypath" # `copypath` copies the current dir path to the clipboard
        "copyfile" # `copyfile <file>` copies file contents to the clipboard
        "dirhistory" # Alt+Left/Right: previous/next directory, Alt+Up: parent
        "fzf" # Ctrl+R history search, Ctrl+T pick files, Alt+C cd into dir, **<TAB>
        "zoxide" # z <part of dir name>, zi for interactive selection
      ];
    };

    # user@host:~ $   (bold green user@host, bold blue path, # instead of $ as root)
    # Runs after oh-my-zsh and replaces the NixOS default prompt.
    promptInit = ''
      PROMPT='%B%F{green}%n@%m%f%b:%B%F{blue}%~%f%b %(!.#.$) '
      RPROMPT=""
    '';

    # These are written to /etc/zshrc after oh-my-zsh loads, so they override
    # both oh-my-zsh's aliases and the NixOS defaults (ls, ll, l).
    shellAliases = {
      ls = "eza --group-directories-first --icons=auto";
      ll = "eza -lagh --group-directories-first --icons=auto";
      lt = "eza --tree --level=2 --icons=auto";
      cat = "bat --paging=never";
    };

    # History
    histSize = 50000;
    # In a directory, so impermanence can persist it
    histFile = "\${XDG_STATE_HOME:-$HOME/.local/state}/zsh/history";

    setOptions = [
      "HIST_FCNTL_LOCK"
      "SHARE_HISTORY" # share history between open terminals
      "EXTENDED_HISTORY" # store timestamps
      "HIST_IGNORE_ALL_DUPS"
      "HIST_IGNORE_SPACE"
      "HIST_REDUCE_BLANKS"
      "AUTO_CD" # type a directory name to cd into it
      "AUTO_PUSHD" # directory stack: cd -<TAB>
      "PUSHD_IGNORE_DUPS"
      "PUSHD_SILENT"
      "INTERACTIVE_COMMENTS" # allow # comments on the command line
    ];

    interactiveShellInit = lib.mkMerge [
      # mkBefore: must run before oh-my-zsh
      (lib.mkBefore ''
        # Keep the completion dump (.zcompdump*) out of $HOME
        ZSH_COMPDUMP="''${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompdump-$ZSH_VERSION"
        [[ -d ''${ZSH_COMPDUMP:h} ]] || mkdir -p ''${ZSH_COMPDUMP:h}
        # zsh doesn't create the history file's directory
        [[ -d ''${HISTFILE:h} ]] || mkdir -p -m 700 ''${HISTFILE:h}
      '')

      # mkAfter: run after oh-my-zsh so its defaults (e.g. its `ls` alias) don't win
      (lib.mkAfter ''
        # Make clipcopy (copypath, copyfile) use OSC 52, which asks your local terminal
        # to put the text on its clipboard.
        clipcopy() {
          printf '\e]52;c;%s\a' "$(base64 -w0 < "''${1:-/dev/stdin}")" > /dev/tty
        }

        # Group completions by type with a header
        # (menu select, case-insensitive matching and colors come from oh-my-zsh)
        zstyle ':completion:*' group-name '''
        zstyle ':completion:*:descriptions' format '%F{yellow}-- %d --%f'

        # Up/down arrows: search history for entries starting with what you typed
        # (oh-my-zsh binds these via terminfo; these cover terminals in normal mode)
        bindkey '^[[A' up-line-or-beginning-search
        bindkey '^[[B' down-line-or-beginning-search

        # dirhistory on Shift+arrows (Termius sends Alt+arrows as Ctrl+arrows)
        bindkey '^[[1;2D' dirhistory_zle_dirhistory_back     # Shift+Left: previous dir
        bindkey '^[[1;2C' dirhistory_zle_dirhistory_future   # Shift+Right: next dir
        bindkey '^[[1;2A' dirhistory_zle_dirhistory_up       # Shift+Up: parent dir
        bindkey '^[[1;2B' dirhistory_zle_dirhistory_down     # Shift+Down: first subdir

        # Ctrl+Backspace: delete previous word
        # Most terminals send ^H; some send ^[^? or ^[[127;5u.
        bindkey '^H' backward-kill-word
        bindkey '^[^?' backward-kill-word
        bindkey '^[[127;5u' backward-kill-word
      '')
    ];
  };
}
