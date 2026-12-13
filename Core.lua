local ADDON, ns = ...
local L = ns.L

-- Most lines a tooltip ever gets, including while Shift is held.
ns.HARD_CAP = 40
-- Highest level any crafted item requires.
ns.LEVEL_CAP = 60

local DEFAULTS = {
    enabled = true,
    maxLines = 8,
    showOptimal = true,
    showMedium = true,
    showEasy = true,
    showTrivial = true,
    minLevel = 0,
    maxLevel = ns.LEVEL_CAP,
    lootOnUnit = true,
    lootOnItem = true,
    lootReagentsOnly = true,
    introShown = false,
    -- The book's Beasts tab: "place" or "kind".
    beastView = "place",
}
ns.DEFAULTS = DEFAULTS

-- Recipes this character knows, keyed by recipe spell ID:
-- { name, icon, diff, prof, out, lvl, reagents = { [itemID] = quantity } }
-- `out` is the item the recipe makes and `lvl` the level required to use it.
ns.recipes = {}

-- itemID -> list of recipe IDs using it, by profession.
local index = {}

local function Print(msg)
    print("|cff33ff99EasyRecipe|r: " .. msg)
end
ns.Print = Print
--------------------------------------------------------------------------------
-- The key binding (Bindings.xml): in the game's Key Bindings, under AddOns.
-- Ctrl+K is set for it once, on the first login with it, when the key is free;
-- changed or cleared there afterwards, it stays so.
--------------------------------------------------------------------------------

BINDING_HEADER_EASYRECIPE = "EasyRecipe"
BINDING_NAME_EASYRECIPE_BOOK = L.BINDING_TOGGLE
function EasyRecipe_ToggleBook() ns.Try(ns.ToggleBook) end

local DEFAULT_KEY = "CTRL-K"

function ns.SetDefaultBinding()
    if ns.db.keySet or not (SetBinding and GetBindingAction and GetBindingKey) then return end
    -- Bindings can't change in combat: the next login tries again.
    if InCombatLockdown and InCombatLockdown() then return end
    ns.db.keySet = true
    if GetBindingKey("EASYRECIPE_BOOK") then return end
    local taken = GetBindingAction(DEFAULT_KEY)
    if taken and taken ~= "" then
        Print(L.KEY_TAKEN:format("Ctrl+K", _G["BINDING_NAME_" .. taken] or taken))
        return
    end
    if SetBinding(DEFAULT_KEY, "EASYRECIPE_BOOK") and SaveBindings and GetCurrentBindingSet then
        SaveBindings(GetCurrentBindingSet())
    end
end

-- The options panel, minimap button and welcome window are extras: one of them
-- failing must not take the others, or the tooltip, down with it.
function ns.Try(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then Print(L.EXTRA_ERROR:format(tostring(err))) end
end

local function CompareRecipes(a, b)
    local ra, rb = ns.recipes[a], ns.recipes[b]
    local pa, pb = ra.prof or "", rb.prof or ""
    if pa ~= pb then return pa < pb end
    local da, db = ra.diff or 4, rb.diff or 4
    if da ~= db then return da < db end
    if ra.name ~= rb.name then return ra.name < rb.name end
    return a < b
end

function ns.RebuildIndex()
    wipe(index)
    for recipeID, recipe in pairs(ns.recipes) do
        for itemID in pairs(recipe.reagents) do
            local list = index[itemID]
            if not list then
                list = {}
                index[itemID] = list
            end
            list[#list + 1] = recipeID
        end
    end
    for _, list in pairs(index) do
        table.sort(list, CompareRecipes)
    end
end

function ns.RecipesFor(itemID)
    return index[itemID]
end

-- Recipes recorded, those whose crafted item is recorded and those whose
-- crafted item's level is.
function ns.Count()
    local total, items, levels = 0, 0, 0
    for _, recipe in pairs(ns.recipes) do
        total = total + 1
        if recipe.out then items = items + 1 end
        if recipe.lvl then levels = levels + 1 end
    end
    return total, items, levels
end

-- Names of the professions this character has recipes recorded for, sorted.
function ns.Professions()
    local seen, names = {}, {}
    for _, recipe in pairs(ns.recipes) do
        local name = recipe.prof
        if name and not seen[name] then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    table.sort(names)
    return names
end

local function InitDB()
    if type(EasyRecipeDB) ~= "table" then EasyRecipeDB = {} end
    for key, value in pairs(DEFAULTS) do
        if type(EasyRecipeDB[key]) ~= type(value) then EasyRecipeDB[key] = value end
    end
    -- An option of earlier versions: the game only lists the recipes a character knows.
    EasyRecipeDB.showUnlearned = nil
    -- LibDBIcon keeps the minimap button's position and visibility here.
    if type(EasyRecipeDB.minimap) ~= "table" then EasyRecipeDB.minimap = {} end
    ns.db = EasyRecipeDB

    if type(EasyRecipeCharDB) ~= "table" then EasyRecipeCharDB = {} end
    local char = EasyRecipeCharDB
    if type(char.recipes) ~= "table" then char.recipes = {} end
    -- Profession name -> true for the professions left out of the tooltip
    -- (and the options panel). The book's icon row has its own table.
    if type(char.hiddenProfs) ~= "table" then char.hiddenProfs = {} end
    if type(char.bookHiddenProfs) ~= "table" then char.bookHiddenProfs = {} end
    -- Older builds wrote the book icons into hiddenProfs, which also hid
    -- recipes from tooltips (Mild Spices → Cooking, Forever potions → First Aid).
    -- Move them once so decluttering the book no longer blanks reagent tips.
    if not char.bookFilterSplit then
        char.bookFilterSplit = true
        if next(char.hiddenProfs) then
            for name, v in pairs(char.hiddenProfs) do
                char.bookHiddenProfs[name] = char.bookHiddenProfs[name] or v
            end
            wipe(char.hiddenProfs)
        end
    end
    -- itemID -> how many the bank held when it was last open.
    if type(char.bank) ~= "table" then char.bank = {} end
    for recipeID, recipe in pairs(char.recipes) do
        if type(recipeID) ~= "number" or type(recipe) ~= "table"
            or type(recipe.name) ~= "string" or type(recipe.reagents) ~= "table"
            or recipe.learned == false then
            char.recipes[recipeID] = nil
        else
            recipe.learned = nil
            if type(recipe.diff) ~= "number" then recipe.diff = nil end
            if type(recipe.prof) ~= "string" or recipe.prof == "" then recipe.prof = nil end
            if type(recipe.out) ~= "number" then recipe.out = nil end
            if type(recipe.lvl) ~= "number" or not recipe.out then recipe.lvl = nil end
        end
    end
    ns.char = char
    ns.recipes = char.recipes
end

local SCAN_EVENTS = { "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED" }

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, arg1, arg2)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON then return end
        self:UnregisterEvent("ADDON_LOADED")
        InitDB()
        ns.RebuildIndex()
        ns.InitLoot()
        if ns.InitBank then ns.InitBank() end
        if ns.InitCart then ns.InitCart() end
        if not ns.HookTooltips() then Print(L.NO_TOOLTIP_API) end
        self:RegisterEvent("PLAYER_LOGIN")
        self:RegisterEvent("NEW_RECIPE_LEARNED")
        self:RegisterEvent("GET_ITEM_INFO_RECEIVED")
        self:RegisterEvent("LOOT_READY")
        self:RegisterEvent("LOOT_OPENED")
        self:RegisterEvent("LOOT_CLOSED")
        for _, name in ipairs(SCAN_EVENTS) do
            self:RegisterEvent(name)
        end
    elseif event == "PLAYER_LOGIN" then
        -- Said once per character: one without professions never has recipes.
        if not ns.char.hinted and next(ns.recipes) == nil then
            ns.char.hinted = true
            Print(L.HINT)
        end
        ns.ResolveLevels()
        if ns.WarmItemNames then ns.WarmItemNames() end
        if ns.WarmRecipeNames then ns.WarmRecipeNames() end
        ns.Try(ns.SetupOptions)
        ns.Try(ns.SetupMinimap)
        ns.Try(ns.SetDefaultBinding)
        if not ns.db.introShown then ns.Try(ns.ShowIntro) end
    elseif event == "NEW_RECIPE_LEARNED" then
        ns.OnRecipeLearned(arg1)
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        ns.OnItemInfo(arg1, arg2)
    elseif event == "LOOT_READY" or event == "LOOT_OPENED" then
        ns.OnLootReady()
    elseif event == "LOOT_CLOSED" then
        ns.OnLootClosed()
    else
        ns.QueueScan()
    end
end)

SLASH_EASYRECIPE1 = "/easyrecipe"
SLASH_EASYRECIPE2 = "/ezr"
SlashCmdList.EASYRECIPE = function(msg)
    local db = ns.db
    local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
    if cmd == "config" then
        ns.OpenOptions()
    elseif cmd == "book" then
        ns.Try(ns.ToggleBook)
    elseif cmd == "intro" then
        ns.Try(ns.ShowIntro)
    elseif cmd == "on" or cmd == "off" then
        db.enabled = cmd == "on"
        Print(db.enabled and L.ENABLED or L.DISABLED)
    elseif cmd == "max" then
        local n = tonumber(arg)
        if n and n >= 1 then
            db.maxLines = math.min(math.floor(n), ns.HARD_CAP)
            Print(L.MAX_SET:format(db.maxLines))
        else
            Print(L.MAX_USAGE)
        end
    elseif cmd == "reset" then
        wipe(ns.recipes)
        ns.RebuildIndex()
        Print(L.RESET)
    elseif cmd == "resetloot" then
        ns.ResetLoot()
        Print(L.LOOT_RESET)
    else
        local total, items, levels = ns.Count()
        Print(L.SCANNED:format(total))
        Print(L.STATUS_LEVELS:format(items, levels))
        Print(L.STATUS_LOOT:format(ns.LootCount()))
        for _, line in ipairs(L.HELP) do
            print("  " .. line)
        end
    end
end
