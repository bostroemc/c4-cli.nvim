local M = {}

function M.setup(opts) end

local function find_fbslib(root_dir)
	local matches = vim.fs.find(function(name)
		return name:match("%.fbslib$") ~= nil
	end, {
		path = root_dir or vim.fn.getcwd(),
		type = "directory",
		limit = 1,
	})
	return matches[1]
end

local lib_path = find_fbslib()
if not lib_path then
	vim.notify("No .fbslib directory found", vim.log.levels.ERROR)
	-- return
end

local actions = {
	{ key = "c", desc = "Bootapp: Compile", cmd = "c4-cli bootapp compile" },
	{
		key = "s",
		desc = "Library: Save Compiled",
		cmd = "c4-cli library save-compiled --project . ./build/ --overwrite",
	},
	{
		key = "S",
		desc = "Library: Save Compiled with documentation",
		cmd = "c4-cli library save-compiled --project . ./build/ --include-libdoc ./doc.lmd --overwrite",
	},
	{ key = "p", desc = "Library: Pack Source", cmd = "c4-cli library pack ../build/ --project . --overwrite" },
	{
		key = "i",
		desc = "Library: Install",
		cmd = "c4-cli library install ./build/ --recursive --repository %LOCALAPPDATA%\\CODESYS-4\\managed-libraries --overwrite",
	},
	{ key = "l", desc = "Library: List references", cmd = "c4-cli library list" },
	{ key = "v", desc = "Version", cmd = "c4-cli version --verbose " },
	{ key = "a", desc = "About", cmd = "c4-cli about " },
}

local function resolve_codesys_file(raw_path)
	local direct_path = vim.trim(raw_path):gsub("%^", "")
	if vim.fn.filereadable(direct_path) == 1 then
		return direct_path
	end

	local root_dir, rel_part = raw_path:match("^(.-)%^\\?(.*)$")
	if root_dir and rel_part then
		-- Strip the '.iecapp' (or similar container) folder name from the root
		local project_dir = vim.fn.fnamemodify(vim.trim(root_dir), ":h")
		local candidate = project_dir .. "\\" .. rel_part
		if vim.fn.filereadable(candidate) == 1 then
			return candidate
		end

		local filename = vim.fn.fnamemodify(rel_part, ":t")
		local matches = vim.fn.globpath(project_dir, "**/" .. filename, false, true)
		if #matches > 0 then
			return matches[1]
		end
	end

	return nil
end

local function parse(lines)
	local qf_items = {}

	for _, line in ipairs(lines) do
		local clean_line = line:gsub("\27%[[0-9;]*m", "")
		local msg, file, lnum, col = clean_line:match("^(.-)%s+([A-Za-z]:\\.-)%s+%((%d+),%s*(%d+),%s*length:%s*%d+%)")

		if msg and file and lnum then
			local real_path = resolve_codesys_file(file)

			if real_path then
				local clean_msg = vim.trim(msg):gsub("^Error:%s*", "")
				table.insert(qf_items, {
					filename = real_path,
					lnum = tonumber(lnum),
					col = tonumber(col) or 1,
					text = clean_msg,
					type = "E",
				})
			else
				vim.notify("CODESYS Jump: Could not find file on disk for " .. file, vim.log.levels.WARN)
			end
		end
	end

	vim.fn.setqflist({}, "r", {
		title = "CODESYS 4 Build",
		items = qf_items,
	})

	if #qf_items > 0 then
		if vim.bo.buftype == "terminal" then
			vim.cmd("wincmd p")
		end
		vim.cmd("copen")
		vim.cmd("cc 1")
	end
end

local function close_existing_c4_term()
	-- 1. Close the Quickfix window and free the entire Quickfix stack
	vim.cmd("cclose")
	vim.fn.setqflist({}, "f")

	-- 2. Wipe both the CODESYS terminal buffer and the Quickfix buffer
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_valid(buf) then
			local is_c4 = vim.b[buf].is_c4_term
			local is_qf = vim.bo[buf].buftype == "quickfix"

			if is_c4 or is_qf then
				vim.api.nvim_buf_delete(buf, { force = true })
			end
		end
	end
end

local function run_c4_command(cmd)
	close_existing_c4_term()

	vim.cmd("botright 12new")
	local temp_buf = vim.api.nvim_get_current_buf()
	-- vim.g.c4_term_buf = term_buf
	vim.bo[temp_buf].bufhidden = "wipe"

	vim.fn.jobstart(cmd, {
		term = true,
		on_exit = function(_, _, _)
			if vim.api.nvim_buf_is_valid(temp_buf) then
				local lines = vim.api.nvim_buf_get_lines(temp_buf, 0, -1, false)
				parse(lines)
			end
		end,
	})
	temp_buf = vim.api.nvim_get_current_buf()
	vim.b[temp_buf].is_c4_term = true

	-- Scroll to the bottom as output streams in, while keeping your cursor in the code window
	vim.cmd("normal! G")
	vim.cmd("wincmd p")
end

function M.open()
	local temp_buf = vim.api.nvim_create_buf(false, true)
	vim.bo[temp_buf].buftype = "nofile"
	vim.bo[temp_buf].bufhidden = "wipe"
	vim.bo[temp_buf].swapfile = false
	vim.bo[temp_buf].filetype = "c4-cli"

	local lines = {}
	local highlights = {}
	local ns = vim.api.nvim_create_namespace("c4_cli_highlight")
	local max_width = 0

	for i, item in ipairs(actions) do
		local prefix = " "
		local key_part = string.format("%s", item.key)
		local sep = " ➜ "
		local line = prefix .. key_part .. sep .. item.desc

		-- local line = string.format("  [%s]  %s", item.key, item.desc)
		table.insert(lines, line)
		table.insert(highlights, {
			line = i - 1,
			sep_start = #prefix + #key_part,
			sep_end = #prefix + #key_part + #sep,
			desc_start = #prefix + #key_part + #sep,
		})

		if #line > max_width then
			max_width = #line
		end
	end
	table.insert(lines, "")
	table.insert(lines, "    󱊷 Close")

	vim.api.nvim_buf_set_lines(temp_buf, 0, -1, false, lines)
	for _, hl in ipairs(highlights) do
		vim.api.nvim_buf_set_extmark(temp_buf, ns, hl.line, hl.sep_start, {
			end_col = hl.sep_end,
			hl_group = "Comment",
		})
		vim.api.nvim_buf_set_extmark(temp_buf, ns, hl.line, hl.desc_start, {
			end_col = #lines[hl.line + 1],
			hl_group = "Special",
		})
	end

	vim.bo[temp_buf].modifiable = false

	-- 3. Configure and open the floating window
	local width = max_width + 4
	local height = #lines
	local win = vim.api.nvim_open_win(temp_buf, true, {
		relative = "editor",
		width = width,
		height = height,
		row = math.floor((vim.o.lines - height) / 2),
		col = math.floor((vim.o.columns - width) / 2),
		style = "minimal",
		border = "rounded",
		title = "CODESYS c4-cli",
		title_pos = "center",
	})

	local opts = { buffer = temp_buf, silent = true, nowait = true }
	for _, item in ipairs(actions) do
		vim.keymap.set("n", item.key, function()
			vim.api.nvim_win_close(win, true)
			run_c4_command(item.cmd)
		end, opts)
	end

	-- Map close keys
	local close_fn = function()
		if vim.api.nvim_win_is_valid(win) then
			vim.api.nvim_win_close(win, true)
		end
	end

	vim.keymap.set("n", "<Esc>", close_fn, opts)
end

local function has_active_buffers()
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_valid(buf) and vim.b[buf].c4_cli_state then
			return true
		end
	end
	return false
end

function M.FS()
	local temp = has_active_buffers()

	pcall(vim.keymap.del, "n", "<leader>k")
	vim.print("Delete c4-cli keymap ", temp)
end

local group = vim.api.nvim_create_augroup("ReopenBufferKeymaps", { clear = true })

vim.api.nvim_create_autocmd({ "BufReadPost", "BufEnter" }, {
	group = group,
	pattern = "*.st", -- change to your file pattern or specific buffer name
	callback = function(args)
		vim.keymap.set("n", "<leader>k", function()
			require("c4_cli").open()
		end, { desc = "Open CODESYS 4 c4-cli Menu" })
	end,
})

vim.api.nvim_create_autocmd("BufWinLeave", {
	pattern = "*.st", -- or a specific buffer/file pattern
	callback = function(ev)
		pcall(vim.keymap.del, "n", "<leader>k")
	end,
})

return M
