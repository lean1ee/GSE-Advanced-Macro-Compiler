# GSE Agent Instructions

Target environment: **WoW Forever (`1.60.1` build `71619`, TOC `16001`)**, Midnight-compatible secret-values / secure button & macro / action-bar APIs.

## Constraints
- **Sync to client**: After editing files in `GSE/`, always run `/mnt/ssd_2/projects/wowPitBull/sync_gse.sh` (validates Lua syntax via `luajit -bl` and syncs both sub-addons — `GSE` and `GSE_GUI` — to WoW `_forever_/Interface/AddOns/`).
- **Consolidated layout**: `Utils`, `LDB`, `Options`, `Help`, and `Actionbar` live inside `GSE/GSE/` (not separate addons). Remove any legacy `GSE_Actionbar`, `GSE_Help`, `GSE_LDB`, `GSE_Options`, `GSE_Utils` folders from WoW `_forever_/Interface/AddOns/` if migrating from an older build to avoid duplicate loading.
- **SavedVariables**: Never modify WoW `SavedVariables` (`GSEOptions`, `GSEStore`, `GSESequences`, `GSEVariables`, `GSEMacros`, `GSE_C`, etc.) while `Wow.exe` is running.
- **External libs**: `GSE/GSE/Lib/` external libraries (Ace3, LibDataBroker-1.1, LibDBIcon-1.0, LibDBCompartment, LibQTip-2.0, LibSharedMedia-3.0, LibEditMode, WagoAnalytics) are `.gitignore`d.
- **Standards**: Follow Blizzard Midnight Secret Values & Combat Lockdown / Taint rules (see shared reference in `../PitBull4/Docs/STANDARDS.md`).
