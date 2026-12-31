-- Adds "Find PR…" to the command palette: type a PR number to find the Pi chat
-- named after it. It goes to the chat's pane if it's open, or reopens the chat
-- in a new tab.

local RG = "/opt/homebrew/bin/rg"
local TERM = "com.superlogical.terminal"
local HOME = os.getenv("HOME")
local SESSIONS = HOME .. "/.pi/agent/sessions"
local REX = HOME .. "/Library/Application Support/com.superlogical.rex/RexServer"
  .. "/Versions/Current/Rex Server.app/Contents/MacOS/rex"

local function must(res, err)
  if err ~= nil then error(err, 0) end
  return res
end

-- Pi chats with a number in their name, the last used first.
local function chats()
  local r = must(rex.exec({
    RG, "--no-heading", "--with-filename", "--no-line-number", "--color", "never",
    "--sortr", "modified", "--max-depth", "2", "--glob", "*.jsonl",
    '^\\{"type":"(session|session_info)"', ".",
  }, { cwd = SESSIONS, timeout = 10 }))
  if not r.ok then error("could not read Pi's chats: " .. r.stderr, 0) end

  local by_file, files = {}, {}
  for file, json in r.stdout:gmatch("%./([^\n]-%.jsonl):([^\n]+)") do
    local entry = rex.json.decode(json)
    if entry.type == "session" then
      by_file[file] = {
        id = entry.id,
        path = SESSIONS .. "/" .. file,
        cwd = entry.cwd,
        started = entry.timestamp:sub(1, 10),
      }
      table.insert(files, file)
    elseif by_file[file] then
      by_file[file].name = entry.name
    end
  end

  local found = {}
  for _, file in ipairs(files) do
    local chat = by_file[file]
    if chat.name and chat.name:find("%d") then table.insert(found, chat) end
  end
  return found
end

local OPEN_PANES = [==[
  local TERM = "com.superlogical.terminal"
  local panes = {}
  for _, session in ipairs(rex.call("session.list").sessions) do
    local id = session.session_id
    rex.session.attach{ session_id = id }
    for _, block in ipairs(rex.session.list_blocks{ session_id = id }.blocks) do
      if block.creator_name == TERM then
        local r = rex.block.call(TERM, "program_resume_records", {
          session_id = id, block_id = block.block_id,
        })
        for _, record in ipairs(r and r.records or {}) do
          if record.program == "pi" and record.command then
            panes[record.command[3]] = {
              session_id = id, window_id = block.window_id, block_id = block.block_id,
            }
          end
        end
      end
    end
  end
  return panes
]==]

-- The pane of each chat that is open now, by chat ID, in every Rex session. An
-- action only reaches its own session, so this runs as a script, which can
-- attach to the others.
local function open_panes()
  local r = must(rex.exec({ REX, "do", "-e", OPEN_PANES }, { timeout = 10 }))
  if not r.ok then error("could not list the open chats: " .. r.stderr, 0) end
  return rex.json.decode(r.stdout)
end

rex.action{
  name = "find_pr",
  title = "Find PR…",
  description = "Go to the Pi chat of a pull request, or reopen it",
  keywords = "github pull request code review pi chat session",
  args = { pr = "string?" },
  run = function(ctx, args)
    local panes = open_panes()
    local items, by_id = {}, {}
    for _, chat in ipairs(chats()) do
      by_id[chat.id] = chat
      table.insert(items, {
        id = chat.id,
        title = chat.name,
        subtitle = chat.cwd:match("([^/]+)/?$") .. " · started " .. chat.started,
        icon = panes[chat.id] and "terminal" or "clock",
        detail = panes[chat.id] and "open" or nil,
      })
    end

    local id, why = rex.ui.pick{
      title = "Find PR",
      placeholder = "Type a PR number",
      value = args.pr,
      items = items,
    }
    if id == nil then
      if why == "cancelled" then return end
      error("could not ask for a PR: " .. why, 0)
    end

    local pane = panes[id]
    if pane then
      if pane.session_id == ctx.session_id then
        must(rex.session.focus_block{ block_id = pane.block_id })
      else
        rex.client.queue("session.select", {
          session_id = pane.session_id, window_id = pane.window_id,
        })
      end
      return
    end

    local chat = by_id[id]
    must(rex.session.new_window{
      window_label = chat.name,
      layout = rex.layout.block{
        flavor = TERM .. ".shell",
        options = {
          cwd = chat.cwd,
          interactive = true,
          command = { "pi", "--session", chat.path },
        },
      },
    })
  end,
}
