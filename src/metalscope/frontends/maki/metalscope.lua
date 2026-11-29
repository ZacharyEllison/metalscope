-- metalscope for Maki: oMLX's models in /model, the picked one started, and /scope.
--
-- `metalscope maki install` (maki_install.py) writes this into ~/.config/maki/lua, the model snapshot into
-- ~/.metalscope/maki.json, and Maki's saved model to the installed one. /model lists the snapshot's models as
-- metalscope-omlx/<id>; picking one runs `metalscope omlx <id>`, which loads it. /scope starts, stops or checks the
-- backend by hand (start also switches Maki to the model).

local CONFIG_PATH = maki.fs.normalize("~/.metalscope/maki.json")
local SETTINGS_PATH = maki.fs.normalize("~/.omlx/settings.json")
local SLUG = "metalscope-omlx"

local function decode(text)
  if not text then return nil end
  local ok, value = pcall(maki.json.decode, text)
  return ok and type(value) == "table" and value or nil
end

local cfg = decode(maki.fs.read(CONFIG_PATH)) or {}
local omlx = cfg.omlx or {}
local command = (type(cfg.command) == "string" and cfg.command ~= "") and cfg.command or "metalscope"
local default_model = type(cfg.default_model) == "string" and cfg.default_model or nil

local function argv(extra)
  local out = { command }
  for _, word in ipairs(extra or {}) do out[#out + 1] = word end
  return out
end

local function flash(text)
  maki.ui.flash(text)
end

local function run(extra, on_exit)
  local id, err = maki.fn.jobstart(argv(extra), { on_exit = on_exit })
  if not id then flash("metalscope could not run: " .. tostring(err)) end
  return id
end

-- oMLX's key, where oMLX keeps it. Read on each request, so a key changed in oMLX.app is picked up.
local function omlx_key()
  local settings = decode(maki.fs.read(SETTINGS_PATH))
  local auth = settings and settings.auth
  return type(auth) == "table" and type(auth.api_key) == "string" and auth.api_key or ""
end

-- oMLX's Qwen chat template reads `enable_thinking` from chat_template_kwargs, as metalscope's status reports.
local function thinking(on)
  return { chat_template_kwargs = { enable_thinking = on } }
end

local rows = {}
for _, model in ipairs(omlx.models or {}) do
  if type(model.id) == "string" and model.id ~= "" then
    local row = { prefixes = { model.id }, tier = "strong" }
    if model.ctx then row.context_window = model.ctx end
    if model.reasoning then
      row.supports_thinking = true
      row.thinking_fields = {
        off = thinking(false), adaptive = thinking(true), minimal = thinking(true),
        low = thinking(true), medium = thinking(true), high = thinking(true),
        xhigh = thinking(true), max = thinking(true),
      }
    end
    if model.vision then row.supports_vision = true end
    rows[#rows + 1] = row
  end
end

maki.provider.register({
  slug = SLUG,
  display_name = "metalscope (oMLX)",
  codec = "openai",
  base_url = (omlx.base_url or "http://127.0.0.1:8000") .. "/v1",
  family = "generic",
  models = rows,
  auth = function()
    local key = omlx_key()
    if key == "" then return { headers = {} } end
    return { headers = { authorization = "Bearer " .. key } }
  end,
})

local function current_model()
  local model = maki.model.get()
  if model and model.provider == SLUG then return model.id end
  return nil
end

local function start_model(name)
  if not name or name == "" then
    flash("metalscope: name a model: /scope start MODEL")
    return
  end
  flash("metalscope: starting " .. name .. " (this can take minutes)")
  run({ "omlx", name }, function(_, code)
    if code == 0 then
      maki.model.set(SLUG .. "/" .. name)
      flash("metalscope: " .. name .. " is ready")
    else
      flash("metalscope: could not start " .. name .. " (exit " .. tostring(code) .. ")")
    end
  end)
end

maki.api.register_command({
  name = "/scope",
  description = "metalscope: start, stop or check the oMLX model it serves",
  nargs = "*",
  handler = function(opts)
    local words = opts.fargs
    local action = words[1]
    if action == "stop" then
      run({ "omlx", "stop" }, function(_, code)
        flash(code == 0 and "metalscope: oMLX stopped" or "metalscope: could not stop oMLX")
      end)
    elseif action == "status" then
      local out = {}
      local id = maki.fn.jobstart(argv({ "status", "--json" }), {
        on_stdout = function(_, line) if line ~= "" then out[#out + 1] = line end end,
        on_exit = function(_, code)
          local status = decode(table.concat(out, "\n"))
          if code ~= 0 or not status then
            flash("metalscope: status failed")
            return
          end
          local o = status.omlx or {}
          local names = {}
          for _, model in ipairs(o.models or {}) do names[#names + 1] = model.name end
          flash("metalscope: oMLX " .. (o.up and "up" or "stopped") .. " · " ..
                (#names > 0 and table.concat(names, ", ") or "no models"))
        end,
      })
      if not id then flash("metalscope: could not run " .. command) end
    elseif action == nil or action == "start" then
      start_model(words[2] or default_model or current_model())
    else
      start_model(action)                                -- /scope MODEL
    end
  end,
})

-- Picking a metalscope model in /model starts it, as the Pi extension does.
local last_started
maki.api.create_autocmd({ "ModelChanged" }, {
  callback = function()
    local model = maki.model.get()
    if not model or model.provider ~= SLUG or model.id == last_started then return end
    last_started = model.id
    start_model(model.id)
  end,
})
