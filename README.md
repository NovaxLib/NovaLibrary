# Nova UI (NovaLibrary)

A touch-first UI library for Roblox with an iOS / ColorOS look, built for phones: edge-swipe to open, a pocket-size bubble, a built-in **Quick Access** picker, DPI + window size controls, config saving and a Rayfield-compatible API.

## Install

```lua
local Nova = loadstring(game:HttpGet("https://raw.githubusercontent.com/NovaxLib/NovaLibrary/main/NovaLib.lua"))()
```

Safer for production (pin a version, with a fallback mirror):

```lua
local function load(urls)
	for _, u in ipairs(urls) do
		local ok, src = pcall(game.HttpGet, game, u)
		if ok and type(src) == "string" and #src > 1000 then
			local fn = loadstring(src)
			if fn then return fn() end
		end
	end
	error("Nova UI: could not download the library")
end
local Nova = load({
	"https://cdn.jsdelivr.net/gh/NovaxLib/NovaLibrary@v1.1.0/NovaLib.lua",
	"https://raw.githubusercontent.com/NovaxLib/NovaLibrary/v1.1.0/NovaLib.lua",
})
```

## 30 seconds

```lua
local ui  = Nova:CreateWindow({ Title = "My Hub" })
local tab = ui:Tab("Main")

tab:Section("Player")
tab:Toggle("God mode", false, function(on) print(on) end)
tab:Slider("Speed", 16, 120, 16, function(v) print(v) end)
tab:Dropdown("Team", { "Red", "Blue" }, "Red", function(v) print(v) end)
tab:Button("Reset", function() print("reset") end)

ui:Notify("Hello", "Loaded", 3, "success")
ui:LoadConfiguration()
```

Every shortcut uses its **name as the flag**, so saving / loading works without extra code.

## Three ways to write the same thing

| Style | Example |
|---|---|
| Shortcut | `tab:Toggle("God mode", false, cb)` |
| Long form | `tab:AddToggle({ Name = "God mode", Default = false, Flag = "god", Quick = true, Callback = cb })` |
| Rayfield | `tab:CreateToggle({ Name = "God mode", CurrentValue = false, Flag = "god", Callback = cb })` |

Handles work with `h.Set(v)` **and** `h:Set(v)`, and expose `.CurrentValue` like Rayfield. Every handle has `h:Get()`, `h:Set(v)`, `h:SetVisible(b)` and `h:Destroy()`.

Rayfield names are accepted too: `CreateWindow{Name, Theme, ToggleUIKeybind, ConfigurationSaving}`, `CreateTab`, `CreateSection`, `CreateSlider{Range, Increment}`, `CreateDropdown{CurrentOption, MultipleOptions}`.

## Shortcuts (on a tab or a section)

| Call | Notes |
|---|---|
| `Toggle(name, default, cb)` | cb(bool) |
| `Checkbox(name, default, cb)` | cb(bool) |
| `Button(name, cb, danger)` | danger = red text |
| `Slider(name, min, max, default, cb, step, suffix)` | step auto-detected |
| `Stepper(name, min, max, default, cb)` | hold to repeat |
| `Dropdown(name, options, default, cb)` | cb(string) |
| `Multi(name, options, defaults, cb)` | cb(list) |
| `Segmented(name, options, default, cb)` | cb(string) |
| `Radio(options, default, cb)` | options may be `{Key, Title, Desc}` |
| `Input(name, placeholder, cb)` | cb(text, enterPressed) |
| `Keybind(name, key, cb, mode)` | mode: `"Press"` `"Toggle"` `"Hold"` |
| `Color(name, color, cb)` | HSV picker |
| `Progress(name)` | `h.Set(0..1, seconds)` |
| `Label(text)` `Paragraph(title, content)` `Value(name, value)` `Divider()` | display only |

Long-form options: `Name, Default, Flag, Callback, Quick, Icon, Min, Max, Step, Suffix, CommitOnly, Options, Multi, Placeholder, Numeric, MaxLength, ClearOnFocus, Mode, Changed, Danger, Text, Title, Content, Value`.

## Window

```lua
Nova:CreateWindow({
	Title = "My Hub",              -- or Name
	Style = "Glass",               -- "Glass" (default) | "iOS" | "ColorOS"
	Mode = "Dark",                 -- "Dark" | "Light"
	Accent = Color3.fromRGB(10,132,255),
	ToggleKey = Enum.KeyCode.RightShift,  -- false to disable
	ShowFPS = true, AutoOpen = true, AutoLoad = true, Protect = false,  -- Protect uses gethui
	ConfigFolder = "MyHub",
	ConfigurationSaving = { Enabled = true, FolderName = "MyHub", FileName = "main" }, -- Rayfield style auto save
	Quick = { rows = 7 },           -- Quick Access defaults
	QuickDefault = { "God mode" },  -- pre-selected shortcuts
	QuickIcons = { ["God mode"] = "rbxassetid://123" },
})
```

| Method | |
|---|---|
| `:Tab(name)` / `:CreateTab(name)` | returns a tab |
| `:Notify(title, body, seconds, type)` or `:Notify{Title,Body,Duration,Type}` | type: `success` `error` `warn` `info` |
| `:Open() :Close() :Minimize() :Toggle() :Destroy()` | |
| `:SelectTab(x)` | switch to a tab |
| `:SetTitle(text)` | change the window title |
| `:SetAutoConfig(name)` | choose the auto-saved config |
| `:OnDestroy(fn)` | run `fn` when the window is destroyed |
| `:SaveConfig(n) :LoadConfig(n) :DeleteConfig(n) :ListConfigs()` | |
| `:LoadConfiguration()` | load the auto config and start auto-saving |
| `:SetStyle() :SetMode() :SetAccent() :SetWindowSize(pct) :SetDPI(pct)` | |
| `:SetRealGlass(bool) :SetGlassFrost(0-100) :GetGlassEngine()` | real glass on/off, frost amount, which engine is drawing ("real" or "simulated (reason)") |
| `.Flags` | `ui.Flags["God mode"]`, `ui.Flags.speed = 50` |
| `.Settings` | `ui.Settings:Section("My hub")` adds to the built-in Settings page |

## Built in (⋯ → Settings)

Appearance, **Window size** (scales the whole menu), **DPI** (scales only what is inside it), animation speed, menu key, configs (save / load / delete / auto-load), menu open / close gestures, Quick Access gesture and picker look. All of it is saved in your configs.

## Glass style

`Style = "Glass"` (the default) is a translucent liquid-glass look: tinted panes, bright specular edges, soft sheen.

On top of that there is an optional **real glass engine** for the main window and the Quick Access box and pill. Roblox has no screen-read API, so the engine rebuilds the 3D world behind the pane with raycasts into an `EditableImage`, bends it with a liquid lens (strong at the rim, gentle ripple inside), frosts it (default 10%, Settings > Appearance > Glass frost) and draws the pane edge with the engine. It only sees the 3D world, not other GUI or textures.

It updates in real time: while the camera moves it scrolls the cached backdrop and corrects it with rays, and while everything is still it keeps refreshing every frame, aimed first at cells next to anything that changed so moving objects are tracked closely (Settings: Live update Off / Smart / Always; Smart polls a fully static scene cheaply).

**Settings > Liquid glass** (only visible while the Glass style is on) controls all of it: real glass on/off, live update, frost, refraction strength, lens depth and zoom, ripple, color split, rim light, edge glow, window tint, control transparency and gloss, quality (Low/Balanced/High), refresh budgets, and a reset button. Buttons, toggles, sliders and cards are transparent in this style and carry their own liquid gloss and edge light.

It switches itself off and the simulated look takes over when `EditableImage` is unavailable, when a frame costs more than about 16 ms for a second and a half while the view moves, or after any error. `Window:GetGlassEngine()` tells you which one is active; the Settings toggle "Real glass" turns it off or back on.

## Quick Access

Drag vertically on the white line at the screen edge: a centered picker appears, slide your finger to a shortcut and release to run it. Every toggle and button is selectable in Settings; `QuickDefault` or `Quick = true` pre-selects it, `Quick = false` hides it.

## Publish your own copy

1. Fork or create a GitHub repo and upload `NovaLib.lua`, `README.md` and a `LICENSE` file (the library is MIT).
2. Raw link: `https://raw.githubusercontent.com/<you>/<repo>/main/NovaLib.lua`
3. Make a release tag (`v1.1.0`). CDN link, cached and fast: `https://cdn.jsdelivr.net/gh/<you>/<repo>@v1.1.0/NovaLib.lua`
4. Replace `NovaxLib/NovaLibrary` in the README and your scripts with your own user and repo.
5. Always tell people to pin a tag instead of `main`: people who load remote code trust you not to change it silently.

## Notes

- One window per script (creating another destroys the first).
- Needs `game:HttpGet` + `loadstring` (executors). Config files need `writefile`; without it configs stay in memory.
- Rayfield's loading screen, key system and icons are accepted and ignored.


## Standalone liquid glass demo
`examples/LiquidGlass_Demo.lua` is the standalone LocalScript the library glass was tuned from: clear 100% glass (3 px grid cells, linear bilinear sampling), optional frost slider (default 0 in the demo), iOS-style glass slider, multi-touch sliders and a scrollable settings panel. The library now uses the same grid and sampling, with frost 10% by default.
