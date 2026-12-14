{
  # Keep signing trust independent of GitHub availability and key rotation.
  # These are the workstation keys also authorized in the host SSH configuration.
  home.file.".ssh/allowed_signers".text = ''
    * ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILy3ExAodweUAWq3torW2iss4A7EXOiZ8GkjjXSGKWhp
    * ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOvd+vu/N2gNxGjdAbEnzV7sUH1zmCYpQW61LzY6WiEj
  '';

  home.file.".config/git/commit_template".source = ./commit_template;

  programs.git = {
    enable = true;
    signing = {
      format = "ssh";
      key = "/home/nic/.ssh/id_ed25519.pub";
      signByDefault = true;
    };

    settings = {
      user.name = "Nicolas Auler";
      user.email = "nickvarauler@gmail.com";

      commit = {
        template = "/home/nic/.config/git/commit_template";
      };
      gpg = {
        ssh.allowedSignersfile = "/home/nic/.ssh/allowed_signers";
      };

      merge = {
        tool = "nvimdiff4";
        prompt = false;
      };
      mergeTool = {
        nvimdiff4 = {
          cmd = "nvim -d $LOCAL $BASE $REMOTE $MERGED -c '$wincmd w' -c 'wincmd J'";
        };
      };
      core.editor = "nvim";
      init.defaultBranch = "main";
    };
  };

  programs.difftastic = {
    enable = true;
    git.enable = true;
  };

  programs.gh = {
    enable = true;
    # extensions = [];
  };

  programs.gh-dash = {
    enable = true;
  };
}
