{
  programs.nixvim = {
    plugins.diffview.enable = true;

    plugins.gitsigns = {
      enable = true;
      settings.trouble = true;
      settings.on_attach = ''
        function(bufnr)
            local gs = package.loaded.gitsigns

            local function map(mode, l, r, opts)
                opts = opts or {}
                opts.buffer = bufnr
                vim.keymap.set(mode, l, r, opts)
            end

            -- Navigation
            map('n', ']c', function()
                if vim.wo.diff then return ']c' end
                vim.schedule(function() gs.nav_hunk('next') end)
                return '<Ignore>'
            end, { expr = true })

            map('n', '[c', function()
                if vim.wo.diff then return '[c' end
                vim.schedule(function() gs.nav_hunk('prev') end)
                return '<Ignore>'
            end, { expr = true })

            -- Actions
            map('n', '<leader>hs', gs.stage_hunk)
            map('n', '<leader>hr', gs.reset_hunk)
            map('v', '<leader>hs', function() gs.stage_hunk { vim.fn.line('.'), vim.fn.line('v') } end)
            map('v', '<leader>hr', function() gs.reset_hunk { vim.fn.line('.'), vim.fn.line('v') } end)
            map('n', '<leader>hS', gs.stage_buffer)
            -- Upstream now unstages the hunk under the cursor, not the last staged hunk.
            map('n', '<leader>hu', gs.stage_hunk)
            map('n', '<leader>hR', gs.reset_buffer)
            map('n', '<leader>hp', gs.preview_hunk)
            map('n', '<leader>hb', function() gs.blame_line { full = true } end)
            map('n', '<leader>tb', gs.toggle_current_line_blame)
            map('n', '<leader>hd', gs.diffthis)
            map('n', '<leader>hD', function() gs.diffthis('~') end)
            -- toggle_deleted removed: use diffview (<leader>hd) instead

            -- Text object
            map({ 'o', 'x' }, 'ih', ':<C-U>Gitsigns select_hunk<CR>')
        end
      '';
    };

    plugins.neogit = {
      enable = true;
      settings.integrations = {
        diffview = true;
        telescope = true;
      };
    };

    # plugins.octo.enable = true;

    keymaps = [
      {
        mode = "n";
        key = "<leader>gs";
        options = {
          silent = false;
          desc = "Neogit [G]ithub Da[S]hboard (or [S]tatus idk)";
        };
        action = "<cmd>Neogit<CR>";
      }
      {
        mode = "n";
        key = "<leader>dv";
        options = {
          silent = true;
          desc = "[D]iff[V]iew open";
        };
        action = "<cmd>DiffviewOpen<CR>";
      }
      {
        mode = "n";
        key = "<leader>dq";
        options = {
          silent = true;
          desc = "[D]iffview [Q]uit";
        };
        action = "<cmd>DiffviewClose<CR>";
      }
      {
        mode = "n";
        key = "<leader>df";
        options = {
          silent = true;
          desc = "[D]iffview [F]ile history (current file)";
        };
        action = "<cmd>DiffviewFileHistory %<CR>";
      }
    ];
  };
}
