-- Adds "Review PR…" to the command palette: pick or type a PR of the repo the
-- focused pane is in, and it opens a tab there with Pi running the
-- my-code-review skill on it, next to the PR in tuicr.

local GH = "/opt/homebrew/bin/gh"
local TERM = "com.superlogical.terminal"

local function gh(dir, ...)
  local r, err = rex.exec({ GH, ... }, { cwd = dir, timeout = 10 })
  if r == nil then return nil, err end
  if not r.ok then return nil, r.stderr end
  return r.stdout
end

local function current_dir(ctx)
  if ctx.block_id == nil then error("no focused pane", 0) end
  local p, err = rex.block.call(TERM, "process", { block_id = ctx.block_id })
  if err ~= nil then error(err, 0) end
  local dir = (p.foreground or {}).cwd
  if dir == nil then error("can't tell which folder this pane is in", 0) end
  return dir
end

-- Fails outside a repo, and when the active gh account can't see the repo.
local function current_repo(dir)
  local out, err = gh(dir, "repo", "view", "--json", "nameWithOwner", "--jq", ".nameWithOwner")
  if out == nil then error("no GitHub repo for " .. dir .. ": " .. err, 0) end
  return (out:gsub("%s+$", ""))
end

-- The repo's PRs waiting for my review. Empty when the search fails, so a
-- number can still be typed.
local function waiting_prs(dir)
  local out = gh(dir, "pr", "list", "--limit", "50",
    "--search", "draft:false user-review-requested:@me", "--json", "number,title,author")
  local items = {}
  for _, pr in ipairs(out and rex.json.decode(out) or {}) do
    table.insert(items, {
      id = tostring(pr.number),
      title = "#" .. pr.number .. " " .. pr.title,
      subtitle = pr.author.login,
      icon = "branch",
    })
  end
  return items
end

-- Accepts 123, #123, or the URL of a PR in this repo.
local function parse(text, repo)
  local url_repo, number = text:match("github%.com/([^/]+/[^/]+)/pull/(%d+)")
  if url_repo and url_repo:lower() ~= repo:lower() then
    error("that PR is in " .. url_repo .. ", but this pane is in " .. repo, 0)
  end
  number = number or text:match("^%s*#?(%d+)%s*$")
  if not number then error("not a PR number or URL: " .. text, 0) end
  return number
end

rex.action{
  name = "review_pr",
  title = "Review PR…",
  description = "Open a tab with Pi reviewing a pull request of the current repo, next to it in tuicr",
  keywords = "github pull request code review pi",
  args = { pr = "string?" },
  run = function(ctx, args)
    local dir = current_dir(ctx)
    local repo = current_repo(dir)

    local answer = args.pr
    if answer == nil then
      local why
      answer, why = rex.ui.pick{
        title = "Review PR in " .. repo,
        placeholder = "Pick a PR, or type a number or URL",
        items = waiting_prs(dir),
        allow_other = true,
      }
      if answer == nil then
        if why == "cancelled" then return end
        error("could not ask for a PR: " .. why, 0)
      end
      if type(answer) == "table" then answer = answer.text end
    end

    local number = parse(answer, repo)
    local name = "Review PR #" .. number
    local _, err = rex.session.new_window{
      window_label = name,
      layout = rex.layout.horizontal(1 / 3,
        rex.layout.block{
          flavor = TERM .. ".shell",
          options = {
            cwd = dir,
            interactive = true,
            command = { "pi", "--name", name, "/skill:my-code-review " .. number },
          },
        },
        rex.layout.block{
          flavor = TERM .. ".shell",
          options = {
            cwd = dir,
            command = { "tuicr", "pr", "https://github.com/" .. repo .. "/pull/" .. number },
          },
        }),
    }
    if err ~= nil then error(err, 0) end
  end,
}
