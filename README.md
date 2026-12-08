# Full Belly

**Know the exact second you can stand up and pull.**

Full Belly is a lightweight WoW Forever addon that automatically appears when you sit down to eat or drink below 100% health or mana, showing clean Blizzard Personal Resource Display-styled progress bars with your percentage, time until full, and regeneration rate per second.

## Features

- **Automatic detection** - Detects eating, drinking, and combo food & drink buffs automatically.
- **Only shows when needed** - Stays completely hidden unless you are actively eating or drinking below 100%, and hides each bar as soon as it hits full.
- **Time until full & regen rate** - Displays current percentage, estimated seconds until full, and per-second regeneration rate.
- **Blizzard-native styling** - Uses the Personal Resource Display bar art and colors so it blends right into the default HUD.
- **Full Edit Mode support** - Move, resize (width, height, bar padding), and toggle individual text elements (name, percent, time until full, rate per second) per Edit Mode layout, with Revert and Reset support.
- **Zero dependencies** - Standalone, lightweight, and secret-value safe on WoW Forever (`Interface: 16001`).

## Commands

- `/fb test` (or `/fullbelly test`) - Toggle a live simulated preview of both bars.
- `/fb edit` - Open Blizzard Edit Mode to move and customize the bars.
- `/fb reset` - Reset bar position, size, and display options to defaults.
- `/fb debug` - Print current aura and resource detection state.

## Installation

Install into `World of Warcraft\_forever_\Interface\AddOns\FullBelly\` and reload your UI (`/reload`).
