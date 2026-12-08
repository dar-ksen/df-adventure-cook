# df-adventure-cook (`adv_cook`)

A standalone **DFHack** script for **Dwarf Fortress (v50+ / Steam)** that brings proper Fortress-style cooking into **Adventure Mode**: prepare multi-ingredient meals at campfires or kitchens, render raw fat into tallow, and clean raw fish on the go.

*[Русская версия / Russian README](README_RU.md)*

## Features

- **4 Meal Complexity Tiers:**
  - **Campfire Roast** (`single`, 1 ingredient)
  - **Easy Meal** (`easy`, 2 ingredients)
  - **Fine Meal** (`fine`, 3 ingredients — requires *Cook* skill level 2+)
  - **Lavish Meal** (`lavish`, 4 ingredients — requires *Cook* skill level 4+)
- **Smart Ingredient Variety:** Automatically prioritizes pulling 1 ingredient from each distinct food category (**Meat/Fish/Organs → Plants/Fruits → Cheese/Eggs → Tallow**), then unique species/types, before duplicating items.
- **Field Processing:**
  - Render raw fat/glob into **Tallow** (`render`).
  - Clean **Raw Fish** into cookable fish (`fish`).
- **Lore-Friendly Mechanics & Balance:**
  - **Tool & Heat Requirements:** Requires a sharp cutting tool (knife, dagger, sword, axe, etc.) for cooking and fish cleaning, plus a heat source within 1 tile (active campfire, kitchen, smelter, forge, kiln, furnace, or magma below a cliff/ramp edge) for cooking and rendering.
  - **Vanilla Progression:** Grants experience to **Cook** and **Fish Cleaning** skills and trains linked attributes (*Agility*, *Analytical Ability*, *Creativity*, *Kinesthetic Sense*, *Endurance*) using vanilla work-tick formulas.
  - **Quality & Stress Relief:** Rolls meal quality based on your *Cook* skill. Meals of *Superior* quality or higher generate positive thoughts (*Satisfaction* / *Pride*) and reduce stress (amplified if your adventurer values *Craftsmanship*).
- **Auto-Packing & Stacking:** Cooked meals, tallow, and cleaned fish are automatically stored in your **Backpack** (falling back to **Box**, **Bag**, or the ground at your feet) and merged with identical stacks.

## Installation

1. Open `adv_cook.lua` in this repository and click **Download raw file** (top-right icon in the file view).
2. Place `adv_cook.lua` into your DFHack scripts directory:
   ```text
   Dwarf Fortress/dfhack-config/scripts/adv_cook.lua
   ```
   *(All helper modules are bundled inside this single file—no extra folders required.)*
3. Launch Dwarf Fortress (or run the command immediately if the game is already running).

## Usage

### Interactive GUI
Open the DFHack console/launcher (`~` or the top-screen button) and run:
```text
adv_cook
```

### Recommended Hotkey
Bind the menu to `Alt+C` in Adventure Mode by running this once in the DFHack console:
```text
keybinding add Alt-C@dungeonmode "adv_cook"
```

### CLI Commands
```text
adv_cook [-h | help]
adv_cook <auto|lavish|fine|easy|single> [<count>|all]
adv_cook render [<count>|all]
adv_cook fish [<count>|all]
adv_cook list
```

**Examples:**
- `adv_cook auto 3` — Cook 3 highest-tier meals allowed by your *Cook* skill and available ingredients.
- `adv_cook lavish all` — Cook as many 4-ingredient Lavish Meals as possible.
- `adv_cook render all` — Render all available raw fat into tallow.
- `adv_cook fish all` — Clean all available raw fish.
- `adv_cook list` — Print all ready-to-cook ingredients in your inventory and at your feet.

## Notes & Limitations

- **Ingredient Scan Range:** The script scans items inside your inventory, worn containers, and directly on the tile beneath your feet.
- **Safety Filters:** Rotten (`rotten`), forbidden (`forbid`), in-use (`in_job`), and artifact items are automatically ignored.
- **Edible Body Parts:** Any edible meat or organ (`CORPSEPIECE` with `EDIBLE_RAW` or `EDIBLE_COOKED`) is treated as a valid meat ingredient—keep an eye on your inventory if you carry butchered parts of sentient creatures!

## Screenshots

| Main Action Menu | Batch Quantity Selection | Cooking Result & XP Gain |
| :---: | :---: | :---: |
| ![Main Menu](images/menu.jpg) | ![Render Fat](images/render.jpg) | ![Cooking Result](images/result.jpg) |

## Feedback

Found a bug or have a balance suggestion? Feel free to open an [Issue](https://github.com/dar-ksen/df-adventure-cook/issues) on GitHub.

## License

This project is licensed under the [MIT License](LICENSE): you are free to use, copy, modify, merge, publish, distribute, sublicense, and sell copies of the script, provided that the copyright notice and the license text are included in all copies or substantial portions of it. The software is provided "as is", without warranty of any kind.
