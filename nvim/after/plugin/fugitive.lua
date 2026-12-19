-- ============================================================================
-- VIM-FUGITIVE - Git Integration
-- ============================================================================
-- Fugitive is a Git wrapper for Vim, providing a comprehensive Git interface.
-- Repo: https://github.com/tpope/vim-fugitive
-- ============================================================================

vim.keymap.set("n", "<leader>gs", vim.cmd.Git, {
    desc = "Git status"
})

vim.keymap.set("n", "<leader>gpl", ":Git pull<CR>", {
    desc = "Git pull"
})

-- :CommitFiles [rev] puts the files a commit changed in the quickfix list, one
-- line per file with its status (M, A, D), and opens the list. With no rev it
-- takes the commit in the current fugitive buffer ("!" to fugitive), or HEAD
-- from an ordinary file. In the list: <CR> opens a file, dv diffs it against
-- the parent, dq closes the diff, ]q and [q move between files.
local EMPTY_TREE = "4b825dc642cb6eb9a060e54bf8d69288fbee4904" -- git's empty tree

local function list_commit_files(from, rev)
    vim.cmd("silent Git! difftool --name-status " .. from .. " " .. rev)
end

vim.api.nvim_create_user_command("CommitFiles", function(opts)
    local rev = opts.args ~= "" and opts.args or "!"
    list_commit_files(rev .. "~", rev)
    -- A first commit has no parent, so git refuses rev~ and the list holds only
    -- its error. Compare with the empty tree instead, which lists every file as
    -- added, as GitHub does.
    local list = vim.fn.getqflist()
    if #list > 0 and list[1].valid == 0 then
        list_commit_files(EMPTY_TREE, rev)
    end
    vim.cmd("copen")
end, { nargs = "?", desc = "List the files a commit changed" })

-- <leader>gf in any commit fugitive opens (from <leader>gcp, :Git log, :Gclog)
vim.api.nvim_create_autocmd("User", {
    pattern = "FugitiveCommit",
    group = vim.api.nvim_create_augroup("gkun_commit_files", { clear = true }),
    callback = function(event)
        vim.keymap.set("n", "<leader>gf", "<Cmd>CommitFiles<CR>", {
            buffer = event.buf,
            desc = "Git commit files"
        })
    end,
})
