# RvrseUI

![RvrseUI Banner](assets/banner.png)

A UI library for Roblox: windows, tabs, controls, a key system, themes and
saved settings, in one file.

**Current release: v4.10.4**

```lua
local RvrseUI = loadstring(game:HttpGet("https://raw.githubusercontent.com/CoderRvrse/RvrseUI/main/RvrseUI.lua"))()
```

- **Docs and examples:** https://coderrvrse.github.io/RvrseUI/
- **Community + support:** https://discord.gg/FJxrnAcawn
- **Issues:** https://github.com/CoderRvrse/RvrseUI/issues

Hubs can point players at their *own* Discord instead — set
`DiscordInvite` once in `CreateWindow` and both the main window and the key
window use it. Left unset, windows show the community invite above; set it to
`false` for no badge at all.

## What is in this repository

| Path | What it is |
| --- | --- |
| `RvrseUI.lua` | The library, built into one file. The line above loads it. |
| `src/` | The source `RvrseUI.lua` is built from. |
| `tools/build.js` | Builds `RvrseUI.lua` from `src/`. |
| `docs/` | The docs site. |

To build it yourself, from the repository root:

```sh
node tools/doctor.js   # checks no line endings were changed on checkout
node tools/build.js    # writes RvrseUI.lua
```

`RvrseUI.lua` is generated, so a change belongs in `src/`, not in that file.

MIT License. Built by CoderRvrse.
