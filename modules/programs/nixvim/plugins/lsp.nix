{lib, ...}: {
  programs.nixvim = {
    plugins.lspconfig.enable = true;
    plugins.lazydev.enable = true;

    lsp = {
      # The legacy module supplied cmp capabilities to each server except clangd.
      servers = builtins.mapAttrs (_: server:
        lib.recursiveUpdate {
          config.capabilities.__raw = ''
            vim.tbl_deep_extend("force", vim.lsp.protocol.make_client_capabilities(),
              require("cmp_nvim_lsp").default_capabilities())
          '';
        }
        server) {
        bashls.enable = true;
        clangd = {
          enable = true;
          config.capabilities.__raw = ''
            vim.tbl_deep_extend("force", vim.lsp.protocol.make_client_capabilities(),
              { offsetEncoding = { "utf-16" } })
          '';
        };
        lua_ls.enable = true;
        # kotlin_lsp is not packaged by the pinned nixpkgs yet.
        kotlin_language_server.enable = true;
        nil_ls = {
          enable = true;
          config.settings.nil.formatting.command = ["alejandra"];
        };
        pyright.enable = true;
        svelte.enable = true;
        ts_ls = {
          enable = true;
          # Preserve the filetypes supplied by the legacy Nixvim LSP module.
          config.filetypes = [
            "javascript"
            "javascriptreact"
            "javascript.jsx"
            "typescript"
            "typescriptreact"
            "typescript.tsx"
          ];
        };
        yamlls.enable = true;
        zls.enable = true;
      };

      keymaps = [
        {
          key = "<leader>f";
          mode = "n";
          lspBufAction = "format";
          options = {
            silent = false;
            desc = "Format";
          };
        }
        {
          key = "<leader>sh";
          mode = "n";
          lspBufAction = "signature_help";
          options = {
            silent = false;
            desc = "Signature Help";
          };
        }
        {
          key = "<leader>vws";
          mode = "n";
          lspBufAction = "workspace_symbol";
          options = {
            silent = false;
            desc = "Workspace symbol";
          };
        }
      ];
    };

    plugins.zig = {
      enable = true;
    };

    plugins.clangd-extensions = {
      enable = true;
      enableOffsetEncodingWorkaround = true;
    };

    plugins.lspsaga = {
      enable = true;

      settings = {
        codeAction.extendGitSigns = false; # this adds gitsigns actions to code actions
        hover.openCmd = "!firefox";
        rename.inSelect = false;
        lightbulb.virtualText = false;
        symbolInWinbar.folderLevel = 2;
      };
    };

    keymaps = [
      # lspsaga
      {
        mode = "n";
        key = "<leader>go";
        options.silent = false;
        action = "<cmd>Lspsaga outline<CR>";
      }
      {
        mode = "n";
        key = "<leader>gr";
        options.silent = false;
        action = "<cmd>Lspsaga finder<CR>";
      }
      {
        mode = "n";
        key = "<leader>wd";
        options.silent = false;
        action = "<cmd>Lspsaga show_workspace_diagnostics ++unfocus<CR>";
      }
      {
        mode = "n";
        key = "<leader>ld";
        options.silent = false;
        action = "<cmd>Lspsaga show_line_diagnostics ++unfocus<CR>";
      }
      {
        mode = "n";
        key = "[d";
        options.silent = false;
        action = "<cmd>Lspsaga diagnostic_jump_prev<CR>";
      }
      {
        mode = "n";
        key = "]d";
        options.silent = false;
        action = "<cmd>Lspsaga diagnostic_jump_next<CR>";
      }
      # {
      #   mode = "n";
      #   key = "]e";
      #   options.silent = false;
      #   action = "<cmd>Lspsaga diagnostic_jump_next<CR>";
      # }
      {
        mode = "n";
        key = "<leader>Pd";
        options.silent = false;
        action = "<cmd>Lspsaga peek_definition<CR>";
      }
      {
        mode = "n";
        key = "<leader>Pt";
        options.silent = false;
        action = "<cmd>Lspsaga peek_type_definition<CR>";
      }
      {
        mode = "n";
        key = "gd";
        options.silent = false;
        action = "<cmd>Lspsaga goto_definition<CR>";
      }
      {
        mode = "n";
        key = "gt";
        options.silent = false;
        action = "<cmd>Lspsaga goto_type_definition<CR>";
      }
      {
        mode = "n";
        key = "<leader>ca";
        options.silent = false;
        action = "<cmd>Lspsaga code_action<CR>";
      }
      {
        mode = "n";
        key = "<leader>rn";
        options.silent = false;
        action = "<cmd>Lspsaga rename ++project<CR>";
      }
      {
        mode = "n";
        key = "K";
        options.silent = false;
        action = "<cmd>Lspsaga hover_doc<CR>";
      }
      {
        mode = "n";
        key = "<leader>K";
        options.silent = false;
        action = "<cmd>Lspsaga hover_doc ++keep<CR>";
      }
      {
        mode = "n";
        key = "<leader>ci";
        options.silent = false;
        action = "<cmd>Lspsaga incoming_calls<CR>";
      }
      {
        mode = "n";
        key = "<leader>co";
        options.silent = false;
        action = "<cmd>Lspsaga outgoing_calls<CR>";
      }
    ];
  };
}
