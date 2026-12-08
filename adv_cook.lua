-- Adventure mode: cook meals, render fat, prepare raw fish.
--[====[

adv_cook
========

Cook meals from the food in your inventory and on the ground under you, render
raw fat into tallow, and clean raw fish. Cooking and fish cleaning need an
edged tool. Cooking and rendering need a heat source within one tile: a
campfire, kitchen, kiln, smelter, forge, furnace, or magma below a cliff edge.
Meals are packed into your backpack, merging with identical ones. Without arguments a menu opens.

Usage
-----

adv_cook [-h]
adv_cook <mode> [<count>|all]
adv_cook render [<count>|all]
adv_cook fish [<count>|all]
adv_cook list

Modes: auto (best meal for your skill), lavish (4 ingredients), fine (3),
easy (2), single (1 ingredient, a campfire roast). The count is the number of
meals (or fat/fish units); the default is 1. The list mode prints the
ingredients counted as ready, with their stack sizes.
]====]
-- Standalone release bundle for DFHack (Dwarf Fortress v50+ Adventure Mode)
-- Repository: https://github.com/dar-ksen/df-adventure-cook
local __mods, __envs = {}, {}
local function reqscript(modname)
    if __envs[modname] then return __envs[modname] end
    local env = setmetatable({ dfhack_flags = { module = true } }, { __index = _G })
    env.reqscript = reqscript
    __envs[modname] = env
    __mods[modname](env)
    return env
end
-- ===== module internal/adv/items =====
__mods['internal/adv/items'] = function(_ENV)
-- Item, container and bar helpers for the adv_* adventure mode scripts.
--@ module = true

if not dfhack_flags.module then
    qerror('internal/adv/items cannot be called directly')
end

-- dfhack.items.remove только помечает предмет (garbage_collect/removed): физически он
-- остаётся в block.items и в инвентаре до тика игры, а в приключении время стоит.
-- Любой скан предметов должен отбрасывать такие "уже удалённые" предметы.
function isLive(item)
    return item ~= nil and not item.flags.garbage_collect and not item.flags.removed
end

-- Предметы на земле в квадрате (2*radius+1)^2 вокруг pos на том же z.
-- Блоки карты обходим один раз, а не по разу на каждый тайл.
-- any_location: брать и предметы в постройках (не только лежащие на земле); лежащие в инвентаре
-- или ёмкостях (in_inventory) по-прежнему не включаются - до них доходят через getContainedItems.
function getItemsInRadius(pos, radius, any_location)
    local items, seen = {}, {}
    local x1, x2 = pos.x - radius, pos.x + radius
    local y1, y2 = pos.y - radius, pos.y + radius
    for bx = x1 - x1 % 16, x2 - x2 % 16, 16 do
        for by = y1 - y1 % 16, y2 - y2 % 16, 16 do
            local block = dfhack.maps.getTileBlock(bx, by, pos.z)
            if block then
                for _, item_id in ipairs(block.items) do
                    local it = df.item.find(item_id)
                    if isLive(it) and not seen[it.id]
                        and ((any_location and not it.flags.in_inventory) or it.flags.on_ground)
                        and it.pos.z == pos.z
                        and it.pos.x >= x1 and it.pos.x <= x2
                        and it.pos.y >= y1 and it.pos.y <= y2 then
                        seen[it.id] = true
                        table.insert(items, it)
                    end
                end
            end
        end
    end
    return items
end

function getItemsAtPos(pos)
    return getItemsInRadius(pos, 0)
end

-- Индекс подтипа спрашиваем у DFHack: getSubtypeDef использует ту же нумерацию,
-- что и createItem, поэтому off-by-one невозможен. Для типов без itemdef вернёт -1.
function findSubtypeIndex(item_type, subtype_id)
    if not item_type or not subtype_id then return -1 end
    local count = dfhack.items.getSubtypeCount(item_type)
    if not count or count == 0 then return -1 end
    for i = 0, count - 1 do
        local def = dfhack.items.getSubtypeDef(item_type, i)
        if def and def.id == subtype_id then return i end
    end
    return -1
end

function findStorageContainer(unit)
    for _, inv in ipairs(unit.inventory) do
        if inv.item:getType() == df.item_type.BACKPACK then return inv.item end
    end
    for _, inv in ipairs(unit.inventory) do
        if inv.item:getType() == df.item_type.BOX then return inv.item end
    end
    for _, inv in ipairs(unit.inventory) do
        if inv.item:getType() == df.item_type.BAG then return inv.item end
    end
    return nil
end

-- У части предметов (бары и т.п.) поля quality нет: чтение бросает исключение.
function qualityOf(item)
    local ok, q = pcall(function() return item.quality end)
    return ok and q or 0
end

-- Типы предметов, которые складываются в один стак при совпадении характеристик.
-- Названия проверяются по игре: нет такого типа в этой версии - просто пропускается.
STACKABLE_TYPES = {}
for _, name in ipairs({
    'FOOD', 'MEAT', 'FISH', 'FISH_RAW', 'EGG', 'CHEESE', 'PLANT', 'PLANT_GROWTH', 'SEEDS', 'GLOB',
    'AMMO', 'BRANCH', 'WOOD', 'ROCK', 'CORPSEPIECE', 'REMAINS', 'VERMIN', 'POWDER_MISC', 'LIQUID_MISC',
    'DRINK', 'THREAD', 'CLOTH', 'SKIN_TANNED', 'BAR', 'BLOCKS', 'ROUGH', 'SMALLGEM', 'COIN',
}) do
    local itype = df.item_type[name]
    if itype ~= nil then STACKABLE_TYPES[itype] = true end
end

function isStackable(item)
    return STACKABLE_TYPES[item:getType()] == true
end

-- У готовой еды (FOOD) стаки различаются составом блюда: сравниваем число ингредиентов.
local function sameDish(a, b)
    if a:getType() ~= df.item_type.FOOD then return true end
    local ok, same = pcall(function() return #a.ingredients == #b.ingredients end)
    return not ok or same
end

-- Можно ли влить b в стак a: оба стакуемых типа, одинаковые подтип, материал, качество и износ.
function canMerge(a, b)
    return a.id ~= b.id and isStackable(a) and sameDish(a, b)
        and a:getType() == b:getType()
        and a:getSubtype() == b:getSubtype()
        and a:getMaterial() == b:getMaterial()
        and a:getMaterialIndex() == b:getMaterialIndex()
        and qualityOf(a) == qualityOf(b)
        and (a.wear or 0) == (b.wear or 0)
        and not a.flags.rotten and not b.flags.rotten
        and not a.flags.in_job and not b.flags.in_job
        and not a.flags.artifact and not b.flags.artifact
end

-- Вливает item в такой же стак внутри контейнера (item при этом удаляется). Возвращает true, если влит.
function mergeIntoContainer(item, container)
    for _, ex in ipairs(dfhack.items.getContainedItems(container) or {}) do
        if isLive(ex) and not ex.flags.forbid and canMerge(ex, item) then
            ex:setStackSize(ex.stack_size + item.stack_size)
            dfhack.items.remove(item)
            return true
        end
    end
    return false
end

-- Кладёт предмет в контейнер, иначе роняет под ноги. Возвращает true, если он в контейнере.
-- allow_merge: влить в такой же стак (в контейнере, иначе на земле под ногами); item при этом удаляется.
function storeOrDropItem(unit, item, container, allow_merge)
    if container then
        if allow_merge and mergeIntoContainer(item, container) then return true end
        if dfhack.items.moveToContainer(item, container) then return true end
    end
    if allow_merge then
        for _, ex in ipairs(getItemsAtPos(unit.pos)) do
            if canMerge(ex, item) then
                ex:setStackSize(ex.stack_size + item.stack_size)
                dfhack.items.remove(item)
                return false
            end
        end
    end
    dfhack.items.moveToGround(item, unit.pos)
    return false
end

-- Металлические бары юнита (инвентарь, ёмкости, пол под ногами), сгруппированные
-- по id неорганики: { [id] = { id, total, items } }.
function collectBarsById(unit)
    local by_id, seen = {}, {}
    local function checkBar(it)
        if not isLive(it) or seen[it.id] or it.flags.in_job or it.flags.forbid then return end
        seen[it.id] = true
        if it:getType() == df.item_type.BAR then
            local mi = dfhack.matinfo.decode(it)
            local inorg_id = mi and mi.inorganic and mi.inorganic.id
            if inorg_id and mi.material and mi.material.flags.IS_METAL then
                if not by_id[inorg_id] then
                    by_id[inorg_id] = { id = inorg_id, total = 0, items = {} }
                end
                by_id[inorg_id].total = by_id[inorg_id].total + it.stack_size
                table.insert(by_id[inorg_id].items, it)
            end
        end
    end
    for _, inv in ipairs(unit.inventory) do
        checkBar(inv.item)
        for _, c in ipairs(dfhack.items.getContainedItems(inv.item)) do checkBar(c) end
    end
    for _, it in ipairs(getItemsAtPos(unit.pos)) do
        checkBar(it)
        for _, c in ipairs(dfhack.items.getContainedItems(it)) do checkBar(c) end
    end
    return by_id
end

-- Списывает count единиц из стеков (бары, камни, ветки...): стек уменьшается, опустевший удаляется.
function consumeStack(stacks, count)
    local rem = count
    for _, it in ipairs(stacks) do
        if rem <= 0 then break end
        local take = math.min(it.stack_size, rem)
        if it.stack_size > take then
            it:setStackSize(it.stack_size - take)
        else
            dfhack.items.remove(it)
        end
        rem = rem - take
    end
end

consumeBars = consumeStack

-- Режущий инструмент: оружие или инструмент с режущей атакой.
function isCuttingTool(item)
    if not isLive(item) then return false end
    local itype = item:getType()
    if itype == df.item_type.WEAPON or itype == df.item_type.TOOL then
        local subtype = item.subtype
        if subtype and subtype.attacks then
            for _, atk in ipairs(subtype.attacks) do
                if atk.edged then return true end
            end
        end
    end
    return false
end

-- Кузница для ковки: Metalsmith's Forge / Magma Forge или просто наковальня рядом
function hasForgeOrAnvil(unit)
    local ux, uy, uz = unit.pos.x, unit.pos.y, unit.pos.z
    for dx = -2, 2 do
        for dy = -2, 2 do
            local bld = dfhack.buildings.findAtTile(xyz2pos(ux + dx, uy + dy, uz))
            if bld and bld:getType() == df.building_type.Workshop then
                local wt = bld:getSubtype()
                if wt == df.workshop_type.MetalsmithsForge or wt == df.workshop_type.MagmaForge then
                    return true
                end
            end
        end
    end
    for _, it in ipairs(getItemsInRadius(unit.pos, 2)) do
        if it:getType() == df.item_type.ANVIL then return true end
    end
    return false
end

-- Все годные для работы предметы юнита: на земле под ногами (в радиусе radius, по умолчанию 0),
-- в инвентаре и в ёмкостях инвентаря (без гнилых, занятых в работе, запрещённых и артефактов).
function scanUnitItems(unit, radius)
    local all, seen = {}, {}
    local function add(it)
        if not isLive(it) or seen[it.id] or it.flags.rotten or it.flags.in_job
            or it.flags.forbid or it.flags.artifact then return end
        seen[it.id] = true
        table.insert(all, it)
    end
    for _, it in ipairs(getItemsInRadius(unit.pos, radius or 0)) do add(it) end
    for _, inv in ipairs(unit.inventory) do
        add(inv.item)
        for _, c_item in ipairs(dfhack.items.getContainedItems(inv.item)) do add(c_item) end
    end
    return all
end

function hasCuttingTool(unit)
    for _, it in ipairs(scanUnitItems(unit)) do
        if isCuttingTool(it) then return true end
    end
    return false
end

-- Создаёт стак сырья без подтипа (нить, ткань, кожа) нужного размера; nil, если игра не создала предмет.
function createStack(unit, itype, mat_type, mat_index, amount, dimension)
    local created = dfhack.items.createItem(unit, itype, -1, mat_type, mat_index)
    local it = created and created[1]
    if not it then return nil end
    if dimension then it.dimension = dimension end
    it:setStackSize(amount)
    return it
end

end
-- ===== module internal/adv/skill_attributes =====
__mods['internal/adv/skill_attributes'] = function(_ENV)
-- Skill -> attributes that grow while the skill is used (data for internal/adv/attributes).
--@ module = true

if not dfhack_flags.module then
    qerror('internal/adv/skill_attributes cannot be called directly')
end

-- Ключи - имена перечисления df.job_skill; physical/mental - имена атрибутов.
-- Привязки взяты с Dwarf Fortress Wiki (Attribute). Верность ключей проверяет в игре
-- debugging_check_skill_keys: имена, которых нет в df.job_skill, модуль attributes пропускает.
-- Правило ванили: каждый перечисленный атрибут растёт одинаково (+1 за 5000 тиков работы).

SKILL_ATTRIBUTES = {
    -- Metalsmith & Stoneworker
    FORGE_WEAPON = { -- Weaponsmith
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    FORGE_ARMOR = { -- Armorsmith
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    FORGE_FURNITURE = { -- Blacksmith
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    METALCRAFT = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    SMELT = { -- Furnace operator
        physical = {"STRENGTH", "TOUGHNESS", "ENDURANCE"},
        mental   = {"ANALYTICAL_ABILITY", "KINESTHETIC_SENSE"}
    },
    EXTRACT_STRAND = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"ANALYTICAL_ABILITY", "KINESTHETIC_SENSE"}
    },
    MINING = {
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS", "ENDURANCE"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    MASONRY = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    CUT_STONE = { -- Stonecutter
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    CARVE_STONE = { -- Stone carver
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    ENGRAVE_STONE = { -- Engraver
        physical = {"AGILITY"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },

    -- Craftsdwarf & Jeweler
    CUTGEM = {
        physical = {"AGILITY"},
        mental   = {"ANALYTICAL_ABILITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    ENCRUSTGEM = {
        physical = {"AGILITY"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    WOODCRAFT = {
        physical = {"AGILITY"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    STONECRAFT = {
        physical = {"AGILITY"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    BONECARVE = {
        physical = {"AGILITY"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    CLOTHESMAKING = {
        physical = {"AGILITY"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    WEAVING = {
        physical = {"AGILITY"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    LEATHERWORK = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    GLASSMAKER = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    POTTERY = {
        physical = {"AGILITY"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    GLAZING = {
        physical = {"AGILITY"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    WAX_WORKING = {
        physical = {"AGILITY"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    PAPERMAKING = {
        physical = {"STRENGTH", "AGILITY"},
        mental   = {"SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    BOOKBINDING = {
        physical = {"AGILITY"},
        mental   = {"SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    KNAPPING = {
        physical = {"STRENGTH", "AGILITY"},
        mental   = {"ANALYTICAL_ABILITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },

    -- Woodworker & Engineer
    CARPENTRY = {
        physical = {"STRENGTH", "AGILITY"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    WOODCUTTING = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    BOWYER = {
        physical = {"AGILITY"},
        mental   = {"CREATIVITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    MECHANICS = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"ANALYTICAL_ABILITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    OPERATE_PUMP = {
        physical = {"STRENGTH", "TOUGHNESS", "ENDURANCE"},
        mental   = {"WILLPOWER", "KINESTHETIC_SENSE"}
    },
    SIEGECRAFT = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"ANALYTICAL_ABILITY", "CREATIVITY", "SPATIAL_SENSE"}
    },
    SIEGEOPERATE = {
        physical = {"STRENGTH", "TOUGHNESS", "ENDURANCE"},
        mental   = {"ANALYTICAL_ABILITY", "FOCUS", "SPATIAL_SENSE"}
    },

    -- Farmer, Food & Processing
    PLANT = { -- Grower
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    HERBALISM = {
        physical = {"AGILITY"},
        mental   = {"MEMORY", "KINESTHETIC_SENSE"}
    },
    COOK = {
        physical = {"AGILITY"},
        mental   = {"ANALYTICAL_ABILITY", "CREATIVITY", "KINESTHETIC_SENSE"}
    },
    BREWING = {
        physical = {"STRENGTH", "AGILITY"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    BUTCHER = {
        physical = {"AGILITY", "ENDURANCE"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    TANNER = {
        physical = {"AGILITY"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    MILLING = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    PROCESSPLANTS = { -- Thresher
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    CHEESEMAKING = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"ANALYTICAL_ABILITY", "CREATIVITY", "KINESTHETIC_SENSE"}
    },
    MILK = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    WOOD_BURNING = {
        physical = {"STRENGTH", "TOUGHNESS", "ENDURANCE"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    LYE_MAKING = {
        physical = {"STRENGTH", "TOUGHNESS", "ENDURANCE"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    SOAP_MAKING = {
        physical = {"STRENGTH", "TOUGHNESS", "ENDURANCE"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    POTASH_MAKING = {
        physical = {"STRENGTH", "TOUGHNESS", "ENDURANCE"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    DYER = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    SPINNING = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    PRESSING = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    BEEKEEPING = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"ANALYTICAL_ABILITY", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    SHEARING = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    GELD = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    FISH = {
        physical = {"STRENGTH", "AGILITY"},
        mental   = {"FOCUS", "PATIENCE", "KINESTHETIC_SENSE"}
    },
    PROCESSFISH = { -- Fish cleaner
        physical = {"AGILITY", "ENDURANCE"},
        mental   = {"KINESTHETIC_SENSE"}
    },
    DISSECT_FISH = {
        physical = {"AGILITY"},
        mental   = {"KINESTHETIC_SENSE"}
    },

    -- Doctor & Ranger
    DIAGNOSE = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY", "INTUITION", "MEMORY"}
    },
    SURGERY = {
        physical = {"AGILITY"},
        mental   = {"FOCUS", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    SET_BONE = {
        physical = {"STRENGTH", "AGILITY"},
        mental   = {"FOCUS", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    SUTURE = {
        physical = {"AGILITY"},
        mental   = {"FOCUS", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    DRESS_WOUNDS = {
        physical = {"AGILITY"},
        mental   = {"SPATIAL_SENSE", "KINESTHETIC_SENSE", "EMPATHY"}
    },
    SNEAK = { -- Ambusher
        physical = {"AGILITY"},
        mental   = {"FOCUS", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    TRAPPING = {
        physical = {"AGILITY"},
        mental   = {"ANALYTICAL_ABILITY", "CREATIVITY", "SPATIAL_SENSE"}
    },
    ANIMALTRAIN = {
        physical = {"AGILITY", "TOUGHNESS", "ENDURANCE"},
        mental   = {"INTUITION", "PATIENCE", "EMPATHY"}
    },
    ANIMALCARE = {
        physical = {"AGILITY"},
        mental   = {"ANALYTICAL_ABILITY", "MEMORY", "EMPATHY"}
    },
    DISSECT_VERMIN = {
        physical = {"AGILITY"},
        mental   = {"KINESTHETIC_SENSE"}
    },

    -- Combat & Military
    AXE = {
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    SWORD = {
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    DAGGER = {
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    MACE = {
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    HAMMER = {
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    SPEAR = {
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    PIKE = {
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    WHIP = {
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    MELEE_COMBAT = { -- Fighter
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    WRESTLING = {
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    GRASP_STRIKE = { -- Striker
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    STANCE_STRIKE = { -- Kicker
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    MISC_WEAPON = {
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    BITE = {
        physical = {"STRENGTH", "TOUGHNESS", "ENDURANCE"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    DODGING = {
        physical = {"AGILITY", "TOUGHNESS", "ENDURANCE"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    SHIELD = {
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    ARMOR = {
        physical = {"STRENGTH", "TOUGHNESS", "ENDURANCE"},
        mental   = {"SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    CROSSBOW = {
        physical = {"AGILITY"},
        mental   = {"FOCUS", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    BOW = {
        physical = {"AGILITY"},
        mental   = {"FOCUS", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    RANGED_COMBAT = { -- Archer
        physical = {"AGILITY"},
        mental   = {"FOCUS", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    BLOWGUN = {
        physical = {"AGILITY"},
        mental   = {"FOCUS", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    THROW = {
        physical = {"STRENGTH", "AGILITY", "TOUGHNESS"},
        mental   = {"FOCUS", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },

    -- Survival, Admin & Misc
    SWIMMING = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    CLIMBING = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    TRACKING = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY", "FOCUS", "INTUITION"}
    },
    SITUATIONAL_AWARENESS = { -- Observer
        physical = {},
        mental   = {"FOCUS", "INTUITION", "SPATIAL_SENSE"}
    },
    CONCENTRATION = {
        physical = {},
        mental   = {"FOCUS", "WILLPOWER", "PATIENCE"}
    },
    DISCIPLINE = {
        physical = {},
        mental   = {"WILLPOWER", "SOCIAL_AWARENESS"}
    },
    APPRAISAL = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY", "INTUITION", "MEMORY"}
    },
    RECORD_KEEPING = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY", "FOCUS", "MEMORY"}
    },
    ORGANIZATION = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY", "CREATIVITY", "SOCIAL_AWARENESS"}
    },


    -- Social & Persuasion
    PERSUASION = {
        physical = {},
        mental   = {"LINGUISTIC_ABILITY", "EMPATHY", "SOCIAL_AWARENESS"}
    },
    NEGOTIATION = {
        physical = {},
        mental   = {"LINGUISTIC_ABILITY", "EMPATHY", "SOCIAL_AWARENESS"}
    },
    JUDGING_INTENT = {
        physical = {},
        mental   = {"INTUITION", "EMPATHY", "SOCIAL_AWARENESS"}
    },
    LYING = {
        physical = {},
        mental   = {"CREATIVITY", "LINGUISTIC_ABILITY", "SOCIAL_AWARENESS"}
    },
    INTIMIDATION = {
        physical = {"AGILITY"},
        mental   = {"LINGUISTIC_ABILITY"}
    },
    CONVERSATION = {
        physical = {},
        mental   = {"LINGUISTIC_ABILITY", "EMPATHY", "SOCIAL_AWARENESS"}
    },
    COMEDY = {
        physical = {"AGILITY"},
        mental   = {"CREATIVITY", "LINGUISTIC_ABILITY"}
    },
    FLATTERY = {
        physical = {},
        mental   = {"LINGUISTIC_ABILITY", "EMPATHY", "SOCIAL_AWARENESS"}
    },
    CONSOLE = {
        physical = {},
        mental   = {"LINGUISTIC_ABILITY", "EMPATHY", "SOCIAL_AWARENESS"}
    },
    PACIFY = {
        physical = {},
        mental   = {"LINGUISTIC_ABILITY", "EMPATHY", "SOCIAL_AWARENESS"}
    },
    INTRIGUE = { -- Schemer
        physical = {},
        mental   = {"INTUITION", "SOCIAL_AWARENESS"}
    },

    -- Leadership, Teaching & Tactics
    LEADERSHIP = {
        physical = {},
        mental   = {"LINGUISTIC_ABILITY", "EMPATHY", "SOCIAL_AWARENESS"}
    },
    TEACHING = {
        physical = {},
        mental   = {"LINGUISTIC_ABILITY", "EMPATHY", "SOCIAL_AWARENESS"}
    },
    KNOWLEDGE_ACQUISITION = { -- Student
        physical = {"AGILITY"},
        mental   = {"ANALYTICAL_ABILITY", "FOCUS", "MEMORY"}
    },
    MILITARY_TACTICS = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY", "INTUITION", "SPATIAL_SENSE"}
    },
    CRUTCH_WALK = {
        physical = {"AGILITY", "ENDURANCE"},
        mental   = {"WILLPOWER", "SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    RIDING = {
        physical = {"AGILITY"},
        mental   = {"SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },

    -- Performance (Music, Dance, Poetry)
    DANCE = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"MUSICALITY", "KINESTHETIC_SENSE"}
    },
    MAKE_MUSIC = { -- Musician
        physical = {},
        mental   = {"FOCUS", "MUSICALITY"}
    },
    SING_MUSIC = { -- Singer
        physical = {},
        mental   = {"FOCUS", "MUSICALITY"}
    },
    PLAY_KEYBOARD_INSTRUMENT = {
        physical = {"AGILITY"},
        mental   = {"FOCUS", "MUSICALITY", "KINESTHETIC_SENSE"}
    },
    PLAY_STRINGED_INSTRUMENT = {
        physical = {"AGILITY"},
        mental   = {"FOCUS", "MUSICALITY", "KINESTHETIC_SENSE"}
    },
    PLAY_WIND_INSTRUMENT = {
        physical = {"AGILITY", "ENDURANCE"},
        mental   = {"FOCUS", "MUSICALITY", "KINESTHETIC_SENSE"}
    },
    PLAY_PERCUSSION_INSTRUMENT = {
        physical = {"STRENGTH", "AGILITY", "ENDURANCE"},
        mental   = {"FOCUS", "MUSICALITY", "KINESTHETIC_SENSE"}
    },
    POETRY = {
        physical = {},
        mental   = {"CREATIVITY", "LINGUISTIC_ABILITY"}
    },
    SPEAKING = {
        physical = {},
        mental   = {"LINGUISTIC_ABILITY", "EMPATHY", "SOCIAL_AWARENESS"}
    },

    -- Scholars & Writers
    WRITING = {
        physical = {},
        mental   = {"CREATIVITY", "LINGUISTIC_ABILITY"}
    },
    PROSE = { -- Wordsmith
        physical = {},
        mental   = {"CREATIVITY", "LINGUISTIC_ABILITY"}
    },
    READING = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY", "FOCUS", "MEMORY"}
    },
    CRITICAL_THINKING = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY"}
    },
    LOGIC = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY"}
    },
    MATHEMATICS = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY", "SPATIAL_SENSE"}
    },
    ASTRONOMY = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY", "SPATIAL_SENSE"}
    },
    CHEMISTRY = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY", "CREATIVITY"}
    },
    GEOGRAPHY = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY", "SPATIAL_SENSE"}
    },
    OPTICS_ENGINEER = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY", "SPATIAL_SENSE"}
    },
    FLUID_ENGINEER = {
        physical = {},
        mental   = {"ANALYTICAL_ABILITY", "SPATIAL_SENSE"}
    },
    COORDINATION = { -- Unused in vanilla
        physical = {"AGILITY"},
        mental   = {"SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
    BALANCE = { -- Unused in vanilla
        physical = {"AGILITY"},
        mental   = {"SPATIAL_SENSE", "KINESTHETIC_SENSE"}
    },
}

end
-- ===== module internal/adv/attributes =====
__mods['internal/adv/attributes'] = function(_ENV)
-- Attribute growth from work for the adv_* adventure mode scripts (vanilla rule).
--@ module = true

if not dfhack_flags.module then
    qerror('internal/adv/attributes cannot be called directly')
end

local skill_attributes = reqscript('internal/adv/skill_attributes')

-- Правило ванили: пока навык используется, счётчик каждого связанного атрибута растёт
-- на 1 раз в 10 тиков, цена улучшения (Cost to Improve) по умолчанию 500 -> +1 пункт
-- за 5000 тиков работы, для КАЖДОГО перечисленного у навыка атрибута (без деления на доли).
-- Рост идёт до индивидуального max_value. Наши скрипты не двигают время, поэтому
-- вызывающий передаёт условную длительность работы в тиках (work_ticks).
TICKS_PER_POINT = 5000

local by_skill_id    -- строится лениво: значение df.job_skill -> { physical, mental }
local unresolved     -- ключи таблицы, которых нет в df.job_skill

local function build()
    by_skill_id, unresolved = {}, {}
    for name, entry in pairs(skill_attributes.SKILL_ATTRIBUTES) do
        local ok, id = pcall(function() return df.job_skill[name] end)
        if ok and id ~= nil then
            by_skill_id[id] = entry
        else
            table.insert(unresolved, name)
        end
    end
    table.sort(unresolved)
end

-- Ключи SKILL_ATTRIBUTES, которых нет в df.job_skill этой версии (они молча пропускаются).
-- Всегда пересобирает таблицу: модуль живёт в игре между вызовами, кэш мог устареть после правки данных.
function getUnresolvedSkillKeys()
    build()
    return unresolved
end

-- Неверное имя поля у структуры DF бросает исключение, поэтому читаем через pcall.
local function getAttr(container, key)
    if not container then return nil end
    local ok, attr = pcall(function() return container[key] end)
    return ok and attr or nil
end

local function labelOf(key)
    return (key:sub(1, 1) .. key:sub(2):lower():gsub('_', ' '))
end

local function apply(attr, key, points, gains)
    if not attr or attr.max_value <= 0 or attr.value >= attr.max_value then return end
    local delta = math.floor(points)
    -- Дробную часть округляем случайно: ожидание сохраняется, состояние между вызовами не нужно.
    if math.random() < points - delta then delta = delta + 1 end
    delta = math.min(delta, attr.max_value - attr.value)
    if delta > 0 then
        attr.value = attr.value + delta
        table.insert(gains, string.format("+%d %s", delta, labelOf(key)))
    end
end

-- Начисляет атрибуты за work_ticks тиков работы навыком skill_id.
-- Возвращает список строк "+1 Strength" (может быть пустым).
function trainByWork(unit, skill_id, work_ticks)
    local gains = {}
    if not unit or skill_id == nil or not work_ticks or work_ticks <= 0 then return gains end
    if not by_skill_id then build() end
    local entry = by_skill_id[skill_id]
    if not entry then return gains end

    local points = work_ticks / TICKS_PER_POINT
    local physical = unit.body and unit.body.physical_attrs
    local soul = unit.status and unit.status.current_soul
    local mental = soul and soul.mental_attrs
    for _, key in ipairs(entry.physical or {}) do apply(getAttr(physical, key), key, points, gains) end
    for _, key in ipairs(entry.mental or {}) do apply(getAttr(mental, key), key, points, gains) end
    return gains
end

end
-- ===== module internal/adv/skills =====
__mods['internal/adv/skills'] = function(_ENV)
-- Skill and quality helpers for the adv_* adventure mode scripts.
--@ module = true

if not dfhack_flags.module then
    qerror('internal/adv/skills cannot be called directly')
end

local attributes = reqscript('internal/adv/attributes')

QUALITY_NAMES = { "", "well-crafted", "finely-crafted", "superior", "exceptional", "masterful" }

function getSkillLevel(unit, skill_id)
    if not unit.status or not unit.status.current_soul then return 0 end
    for _, s in ipairs(unit.status.current_soul.skills) do
        if s.id == skill_id then return s.rating end
    end
    return 0
end

-- Начисляет опыт навыка. Если задан work_ticks (условная длительность работы в тиках),
-- заодно растут атрибуты навыка по правилу ванили (см. internal/adv/attributes).
-- Возвращает список строк с прибавками атрибутов, например { "+1 Strength" } (может быть пустым).
function addSkillExp(unit, skill_id, amount, default_name, work_ticks)
    if not unit.status or not unit.status.current_soul then return {} end
    local skills = unit.status.current_soul.skills
    local found = nil
    for _, s in ipairs(skills) do
        if s.id == skill_id then found = s break end
    end
    if not found then
        found = df.unit_skill:new()
        found.id = skill_id
        found.rating = 0
        found.experience = 0
        skills:insert('#', found)
    end
    found.experience = found.experience + amount
    while (500 + found.rating * 100) <= found.experience do
        found.experience = found.experience - (500 + found.rating * 100)
        found.rating = found.rating + 1
        local sname = df.job_skill.attrs[skill_id].caption or default_name or "this skill"
        dfhack.gui.showAnnouncement("You have become more skilled in " .. sname ..
            "! (Level " .. found.rating .. ")", COLOR_LIGHTCYAN)
    end
    return attributes.trainByWork(unit, skill_id, work_ticks)
end

-- " [+1 Strength, +1 Endurance]" для дописывания к сообщению; "" если прибавок нет.
function formatAttrGains(gains)
    if not gains or #gains == 0 then return "" end
    return " [" .. table.concat(gains, ", ") .. "]"
end

-- Сливает прибавки нескольких вызовов ("+1 Agility", "+1 Agility" -> "+2 Agility"), порядок по первому появлению.
function mergeAttrGains(gains)
    local order, sums = {}, {}
    for _, g in ipairs(gains) do
        local n, name = g:match("^%+(%d+) (.+)$")
        if n then
            if not sums[name] then
                sums[name] = 0
                table.insert(order, name)
            end
            sums[name] = sums[name] + tonumber(n)
        end
    end
    local merged = {}
    for _, name in ipairs(order) do table.insert(merged, "+" .. sums[name] .. " " .. name) end
    return merged
end

-- Качество как в крепости: бросок, масштабируемый навыком
function rollQuality(skill)
    local r = math.random(100) + skill * 2
    if r >= 130 then return 5
    elseif r >= 120 then return 4
    elseif r >= 110 then return 3
    elseif r >= 100 then return 2
    elseif r >= 90  then return 1
    else return 0 end
end

end
-- ===== module internal/adv/mood =====
__mods['internal/adv/mood'] = function(_ENV)
-- Mood and stress reactions of the adv_* adventure mode scripts.
--@ module = true

if not dfhack_flags.module then
    qerror('internal/adv/mood cannot be called directly')
end

local function getValueStrength(pers, val_name)
    if not pers or not pers.values then return 0 end
    for _, v in ipairs(pers.values) do
        if df.value_type[v.type] == val_name then
            return v.strength or 0
        end
    end
    return 0
end

-- Реакция на качество изделия (как в крепости: гордость за шедевр, удовлетворение от хорошей вещи).
-- stress: необязательные изменения стресса { [5] = шедевр, [4] = превосходное, [3] = отличное }.
-- Возвращает изменение стресса (отрицательное или 0).
function applyCraftQualityReaction(unit, product_item, quality, stress)
    stress = stress or { [5] = -350, [4] = -180, [3] = -100 }
    if quality < 3 then return 0 end
    local soul = unit.status and unit.status.current_soul
    if not soul or not soul.personality then return 0 end
    local pers = soul.personality

    local craft_val = getValueStrength(pers, "CRAFTSMANSHIP")
    local stress_delta = 0

    local function addMood(emotion_name, thought_name, subthought_val, strength, rel_strength)
        if not pers.emotions then return end
        local emotion = df.emotion_type[emotion_name]
        local thought = df.unit_thought_type[thought_name]
        if not emotion or not thought then return end

        local ok, em = pcall(function() return df.personality_moodst:new() end)
        if ok and em then
            em.type = emotion
            em.thought = thought
            em.subthought = subthought_val or 0
            em.strength = strength
            em.relative_strength = rel_strength or 10
            em.severity = 0
            em.next_overcome_timer = 0
            em.year = df.global.cur_year
            em.year_tick = df.global.cur_year_tick
            pers.emotions:insert('#', em)
        end
    end

    if quality >= 5 then
        local thought = df.unit_thought_type["MakeMasterwork"] and "MakeMasterwork" or "CraftedMasterwork"
        addMood("PRIDE", thought, product_item.id, 5, 65)
        stress_delta = stress[5]
    elseif quality == 4 then
        local thought = df.unit_thought_type["CraftedGoodItem"] and "CraftedGoodItem" or "SatisfiedAtWork"
        addMood("SATISFACTION", thought, product_item.id, 4, 45)
        stress_delta = stress[4]
    else
        local thought = df.unit_thought_type["CraftedGoodItem"] and "CraftedGoodItem" or "SatisfiedAtWork"
        addMood("SATISFACTION", thought, product_item.id, 3, 35)
        stress_delta = stress[3]
    end

    if craft_val >= 10 then
        stress_delta = math.floor(stress_delta * 1.35)
    end

    if pers.stress ~= nil then
        pers.stress = math.max(-25000, pers.stress + stress_delta)
    end

    return stress_delta
end

end
-- ===== module internal/adv/heat =====
__mods['internal/adv/heat'] = function(_ENV)
-- Heat sources next to an adventurer (campfire, workshop, furnace, magma).
--@ module = true

if not dfhack_flags.module then
    qerror('internal/adv/heat cannot be called directly')
end

local HEAT_WORKSHOPS = {
    [df.workshop_type.Kitchen] = true,
    [df.workshop_type.MetalsmithsForge] = true,
    [df.workshop_type.MagmaForge] = true,
}
-- Обжиговые печи и плавильни - это building_type.Furnace (furnace_type), а не Workshop.

-- Ищет источник тепла на соседних клетках (3x3 вокруг юнита). Возвращает вид источника
-- ("campfire", "workshop", "furnace", "magma") или nil.
function findHeatSource(unit)
    local ux, uy, uz = dfhack.units.getPosition(unit)
    if not ux then return nil end

    for dx = -1, 1 do
        for dy = -1, 1 do
            local tx, ty = ux + dx, uy + dy

            local ttype = dfhack.maps.getTileType(tx, ty, uz)
            if ttype == df.tiletype.Campfire then
                return "campfire"
            end

            local bld = dfhack.buildings.findAtTile(tx, ty, uz)
            if bld then
                local btype = bld:getType()
                if btype == df.building_type.Workshop and HEAT_WORKSHOPS[bld:getSubtype()] then
                    return "workshop"
                elseif btype == df.building_type.Furnace then
                    return "furnace"
                end
            end

            -- Магма на уровень ниже у края обрыва или разлома
            local shape = ttype and df.tiletype.attrs[ttype].shape
            if shape == df.tiletype_shape.RAMP_TOP or shape == df.tiletype_shape.EMPTY then
                local flags_below = dfhack.maps.getTileFlags(tx, ty, uz - 1)
                if flags_below and flags_below.flow_size > 0 and flags_below.liquid_type == true then
                    return "magma"
                end
            end
        end
    end

    return nil
end

function hasHeatSource(unit)
    return findHeatSource(unit) ~= nil
end

end
-- ===== main: adv_cook =====
local argparse = require('argparse')
local dialogs = require('gui.dialogs')
local items = reqscript('internal/adv/items')
local skills = reqscript('internal/adv/skills')
local mood = reqscript('internal/adv/mood')
local heat = reqscript('internal/adv/heat')

local opts = {}
local positionals = argparse.processArgsGetopt({...}, {
    { 'h', 'help', handler = function() opts.help = true end },
})
if opts.help or positionals[1] == 'help' then
    print(dfhack.script_help())
    return
end

local adv = dfhack.world.getAdventurer()
if not adv then qerror("Adventure mode only!") end

-- Наши скрипты не двигают игровое время: длительность работы - условные константы
-- (нужны для роста атрибутов, см. internal/adv/attributes).
local COOK_TICKS   = 400   -- одно блюдо
local RENDER_TICKS = 150   -- единица жира
local FISH_TICKS   = 150   -- единица рыбы

-- Стресс за блюда высокого качества (чуть сильнее, чем за поделки)
local COOK_STRESS = { [5] = -400, [4] = -220, [3] = -120 }

local function scanItems(unit, filterFn)
    local list = {}
    for _, it in ipairs(items.scanUnitItems(unit)) do
        if filterFn(it) then table.insert(list, it) end
    end
    return list
end

-- Последнее сообщение о результате: дублируется в меню, чтобы было видно, что работа выполнена
local last_result
local function announce(msg, color)
    last_result = msg
    dfhack.gui.showAnnouncement(msg, color)
end

local function resultNote()
    return last_result and ("\n\n" .. last_result) or ""
end

local function requireHeat()
    if heat.hasHeatSource(adv) then return true end
    announce("You need a heat source next to you (campfire, kitchen, furnace, magma).", COLOR_YELLOW)
    return false
end

local function storageNote(in_container)
    return in_container and "in your bag" or "at your feet"
end

-- 2. Определение материала для вытапливания жира (Tallow)
local function getRenderMaterial(it)
    local mi = dfhack.matinfo.decode(it)
    if mi and mi.material then
        local rp = mi.material.reaction_product
        if rp and rp.id and #rp.id > 0 then
            for i = 0, #rp.id - 1 do
                local id_str = rp.id[i]
                if type(id_str) == "userdata" then id_str = id_str.value end
                if id_str == "RENDER_MAT" then
                    return rp.material.mat_type[i], rp.material.mat_index[i], mi
                end
            end
        end
        if mi.material.flags.EDIBLE_VERMIN and not mi.material.flags.EDIBLE_COOKED then
            if mi.creature then
                for _, cmat in ipairs(mi.creature.material) do
                    if cmat.id == "TALLOW" then
                        local tmi = dfhack.matinfo.find("CREATURE", mi.creature.creature_id, "TALLOW")
                        if tmi then
                            return tmi.type, tmi.index, mi
                        end
                    end
                end
            end
        end
    end
    return nil
end

-- 3. Проверка пригодности ингредиентов (Tallow вместо сырого жира, FISH вместо FISH_RAW)
local function isValidIngredient(item)
    if not item or item.flags.rotten or item.flags.in_job or item.flags.forbid then
        return false
    end
    local itype = item:getType()
    if itype == df.item_type.MEAT or
       itype == df.item_type.FISH or
       itype == df.item_type.EGG or
       itype == df.item_type.CHEESE then
        return true
    end
    if itype == df.item_type.GLOB then
        local mat = dfhack.matinfo.decode(item)
        if mat and mat.material and mat.material.flags.EDIBLE_COOKED then
            return true
        end
        return false
    end
    if itype == df.item_type.PLANT or
       itype == df.item_type.PLANT_GROWTH or
       itype == df.item_type.CORPSEPIECE then
        local mat = dfhack.matinfo.decode(item)
        if mat and mat.material and (mat.material.flags.EDIBLE_COOKED or mat.material.flags.EDIBLE_RAW) then
            return true
        end
    end
    return false
end

local function countAvailableUnits(pool)
    local total = 0
    for _, it in ipairs(pool) do
        total = total + (it.stack_size or 1)
    end
    return total
end

-- Выбирает до max_count единиц ингредиентов, учитывая stack_size (с приоритетом на разные типы)
local function getIngredientGroupRank(it)
    local itype = it:getType()
    if itype == df.item_type.MEAT or itype == df.item_type.FISH or itype == df.item_type.CORPSEPIECE then
        return 1 -- Мясо, рыба и потроха
    elseif itype == df.item_type.PLANT or itype == df.item_type.PLANT_GROWTH then
        return 2 -- Растения, овощи и ягоды
    elseif itype == df.item_type.CHEESE or itype == df.item_type.EGG then
        return 3 -- Сыр и яйца
    elseif itype == df.item_type.GLOB then
        return 4 -- Топлёный жир / сало
    end
    return 5
end

local function selectBestIngredients(pool, max_count)
    local chosen = {}
    local counts_taken = {}

    -- Группируем все доступные предметы по уникальному виду (тип + материал)
    local groups = {}
    local group_map = {}
    for _, it in ipairs(pool) do
        local avail = it.stack_size or 1
        if avail > 0 then
            local key = tostring(it:getType()) .. "_" .. tostring(it:getMaterial()) .. "_" .. tostring(it:getMaterialIndex())
            if not group_map[key] then
                local g = {
                    key = key,
                    rank = getIngredientGroupRank(it),
                    total = 0,
                    items = {},
                }
                group_map[key] = g
                table.insert(groups, g)
            end
            group_map[key].total = group_map[key].total + avail
            table.insert(group_map[key].items, it)
        end
    end

    -- Сортируем: сначала разные пищевые категории, внутри категории — самые крупные стопки
    table.sort(groups, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.total > b.total
    end)

    local function takeOneFromGroup(g)
        for _, it in ipairs(g.items) do
            local used = counts_taken[it.id] or 0
            if (it.stack_size or 1) > used then
                counts_taken[it.id] = used + 1
                table.insert(chosen, it)
                return true
            end
        end
        return false
    end

    -- Проход 1: по 1 единице из каждой уникальной пищевой категории (Мясо -> Растения -> Сыр -> Сало)
    local used_ranks = {}
    for _, g in ipairs(groups) do
        if #chosen >= max_count then break end
        if not used_ranks[g.rank] and takeOneFromGroup(g) then
            used_ranks[g.rank] = true
        end
    end

    -- Проход 2: добираем по 1 единице из остальных уникальных видов продуктов (другие органы, ягоды и т.д.)
    if #chosen < max_count then
        local used_keys = {}
        for _, it in ipairs(chosen) do
            local k = tostring(it:getType()) .. "_" .. tostring(it:getMaterial()) .. "_" .. tostring(it:getMaterialIndex())
            used_keys[k] = true
        end
        for _, g in ipairs(groups) do
            if #chosen >= max_count then break end
            if not used_keys[g.key] and takeOneFromGroup(g) then
                used_keys[g.key] = true
            end
        end
    end

    -- Проход 3: если уникальных видов всё равно меньше max_count — добираем из оставшихся стопок
    if #chosen < max_count then
        local added = true
        while #chosen < max_count and added do
            added = false
            for _, g in ipairs(groups) do
                if #chosen >= max_count then break end
                if takeOneFromGroup(g) then
                    added = true
                end
            end
        end
    end

    return chosen
end


-- 5. Переработка жира и разделка рыбы (с авто-объединением в сумке)
local function renderFat(count)
    if not requireHeat() then return end
    local fats = scanItems(adv, function(it)
        if it:getType() == df.item_type.GLOB or it:getType() == df.item_type.CORPSEPIECE then
            return getRenderMaterial(it) ~= nil
        end
        return false
    end)

    local total = countAvailableUnits(fats)
    if total == 0 then
        announce("No raw fat found to render!", COLOR_YELLOW)
        return
    end

    local to_render = count and math.min(count, total) or total
    local rendered = 0
    local last_name = "fat"
    local container = items.findStorageContainer(adv)

    for _, f in ipairs(fats) do
        if rendered >= to_render then break end
        local t_mt, t_mi, src_mi = getRenderMaterial(f)
        if t_mt then
            local take = math.min(f.stack_size, to_render - rendered)
            local tallow = items.createStack(adv, df.item_type.GLOB, t_mt, t_mi, take)
            if not tallow then
                announce("Could not render fat; the rest is kept.", COLOR_YELLOW)
                break
            end
            last_name = src_mi and src_mi:toString() or "fat"
            items.consumeStack({ f }, take)
            items.storeOrDropItem(adv, tallow, container, true)
            rendered = rendered + take
        end
    end

    if rendered > 0 then
        local xp = 25 * rendered
        local gains = skills.addSkillExp(adv, df.job_skill.COOK, xp, "Cook", RENDER_TICKS * rendered)
        announce("Rendered " .. rendered .. " " .. last_name .. " into tallow (+" .. xp ..
            " Cook XP)" .. skills.formatAttrGains(gains) .. "!", COLOR_LIGHTGREEN)
    end
end

local function prepareRawFish(count)
    if not items.hasCuttingTool(adv) then
        announce("You need a sharp cutting tool to prepare raw fish!", COLOR_YELLOW)
        return
    end

    local raw_fish = scanItems(adv, function(it)
        return it:getType() == df.item_type.FISH_RAW
    end)

    local total = countAvailableUnits(raw_fish)
    if total == 0 then
        announce("No raw fish found to prepare!", COLOR_YELLOW)
        return
    end

    local to_prep = count and math.min(count, total) or total
    local prepped = 0
    local last_name = "fish"
    local container = items.findStorageContainer(adv)

    for _, rf in ipairs(raw_fish) do
        if prepped >= to_prep then break end
        local take = math.min(rf.stack_size, to_prep - prepped)
        local mi = dfhack.matinfo.decode(rf)
        local fish = items.createStack(adv, df.item_type.FISH, rf:getMaterial(), rf:getMaterialIndex(), take)
        if not fish then
            announce("Could not prepare fish; the rest is kept.", COLOR_YELLOW)
            break
        end
        last_name = mi and mi:toString() or "fish"
        items.consumeStack({ rf }, take)
        items.storeOrDropItem(adv, fish, container, true)
        prepped = prepped + take
    end

    if prepped > 0 then
        local xp = 25 * prepped
        local gains = skills.addSkillExp(adv, df.job_skill.PROCESSFISH, xp, "Fish Cleaning", FISH_TICKS * prepped)
        announce("Prepared " .. prepped .. " " .. last_name .. " (+" .. xp ..
            " Fish Cleaning XP)" .. skills.formatAttrGains(gains) .. "!", COLOR_LIGHTGREEN)
    end
end

-- 6. Основная функция готовки блюд
local function runCook(tier_mode, max_meals)
    if not items.hasCuttingTool(adv) then
        announce("You need a sharp cutting tool (knife, dagger, sword, axe) to prepare food.", COLOR_YELLOW)
        return
    end
    if not requireHeat() then return end

    local container = items.findStorageContainer(adv)
    local meals_cooked = 0
    local total_xp = 0
    local total_stress_delta = 0
    local last_label = ""
    local last_storage = ""
    local gains, all_gains = {}, nil
    local create_failed = false

    while not max_meals or meals_cooked < max_meals do
        local ingredients_pool = scanItems(adv, isValidIngredient)
        local total_units = countAvailableUnits(ingredients_pool)
        if total_units == 0 then
            break
        end

        local cook_lvl = skills.getSkillLevel(adv, df.job_skill.COOK)
        local target_count = 1
        local food_subtype = 0
        local meal_label = "Easy Meal"

        if tier_mode == "lavish" then
            if total_units < 4 then break end
            target_count = 4
            food_subtype = 2
            meal_label = "Lavish Meal"
        elseif tier_mode == "fine" then
            if total_units < 3 then break end
            target_count = 3
            food_subtype = 1
            meal_label = "Fine Meal"
        elseif tier_mode == "easy" then
            if total_units < 2 then break end
            target_count = 2
            food_subtype = 0
            meal_label = "Easy Meal"
        elseif tier_mode == "single" then
            target_count = 1
            food_subtype = 0
            meal_label = "Campfire Roast"
        else -- "auto"
            if 4 <= total_units and 4 <= cook_lvl then
                target_count = 4
                food_subtype = 2
                meal_label = "Lavish Meal"
            elseif 3 <= total_units and 2 <= cook_lvl then
                target_count = 3
                food_subtype = 1
                meal_label = "Fine Meal"
            elseif 2 <= total_units then
                target_count = 2
                food_subtype = 0
                meal_label = "Easy Meal"
            else
                target_count = 1
                food_subtype = 0
                meal_label = "Campfire Roast"
            end
        end

        local chosen = selectBestIngredients(ingredients_pool, target_count)
        if #chosen < target_count then break end

        local quality = skills.rollQuality(cook_lvl)

        local mat_type = chosen[1]:getMaterial()
        local mat_index = chosen[1]:getMaterialIndex()

        local created = dfhack.items.createItem(adv, df.item_type.FOOD, food_subtype, mat_type, mat_index)
        if not created or #created == 0 then
            announce("Failed to create meal item.", COLOR_LIGHTRED)
            create_failed = true
            break
        end

        local food = created[1]
        food.quality = quality

        local consume_counts = {}
        local unique_items = {}
        for _, ing in ipairs(chosen) do
            food.ingredients:insert('#', {
                new = true,
                item_type = ing:getType(),
                item_subtype = ing:getSubtype(),
                mat_type = ing:getMaterial(),
                mat_index = ing:getMaterialIndex(),
                quality = ing:getQuality(),
            })
            if not consume_counts[ing.id] then
                consume_counts[ing.id] = 0
                table.insert(unique_items, ing)
            end
            consume_counts[ing.id] = consume_counts[ing.id] + 1
        end

        for _, ing in ipairs(unique_items) do
            local take = consume_counts[ing.id]
            if ing.stack_size > take then
                ing:setStackSize(ing.stack_size - take)
            else
                dfhack.items.remove(ing)
            end
        end

        total_stress_delta = total_stress_delta + mood.applyCraftQualityReaction(adv, food, quality, COOK_STRESS)
        last_storage = storageNote(items.storeOrDropItem(adv, food, container, true))

        local xp_gain = 40 * #chosen
        all_gains = skills.addSkillExp(adv, df.job_skill.COOK, xp_gain, "Cook", COOK_TICKS)
        for _, g in ipairs(all_gains) do table.insert(gains, g) end
        total_xp = total_xp + xp_gain
        meals_cooked = meals_cooked + 1
        last_label = meal_label
    end

    local gain_note = skills.formatAttrGains(skills.mergeAttrGains(gains))
    local mood_note = (total_stress_delta < 0) and string.format(" | Mood: %d Stress", total_stress_delta) or ""
    if meals_cooked == 0 then
        if create_failed then return end
        announce("Not enough prepared ingredients! Render raw fat into tallow or clean raw fish first.", COLOR_YELLOW)
    elseif meals_cooked == 1 then
        announce("Cooked a " .. last_label .. " and " .. last_storage .. "! (+" .. total_xp .. " Cook XP" .. mood_note .. ")" .. gain_note, COLOR_LIGHTGREEN)
    else
        announce("Cooked " .. meals_cooked .. " meals (" .. last_label .. ") and " .. last_storage .. "! (+" .. total_xp .. " Cook XP" .. mood_note .. ")" .. gain_note, COLOR_LIGHTGREEN)
    end
end

-- 7. Интерактивное меню UI
-- Пункт "назад" в конце списка; Esc в диалоге делает то же самое (on_cancel)
local function withBack(choices)
    table.insert(choices, { text = "<< Back", back = true })
    return choices
end

local COOK_TIERS = {
    { text = "Auto Cook (Best available for skill)", mode = "auto",    need = 1 },
    { text = "Lavish Meal (4 ingredients)",          mode = "lavish",  need = 4 },
    { text = "Fine Meal (3 ingredients)",            mode = "fine",    need = 3 },
    { text = "Easy Meal (2 ingredients)",            mode = "easy",    need = 2 },
    { text = "Single Roast (1 ingredient)",          mode = "single",  need = 1 },
}

local showCookMenu  -- forward declaration

local function countStock()
    local ready = countAvailableUnits(scanItems(adv, isValidIngredient))
    local fat = countAvailableUnits(scanItems(adv, function(it)
        return (it:getType() == df.item_type.GLOB or it:getType() == df.item_type.CORPSEPIECE) and getRenderMaterial(it) ~= nil
    end))
    local fish = countAvailableUnits(scanItems(adv, function(it) return it:getType() == df.item_type.FISH_RAW end))
    return ready, fat, fish
end

-- max_fn пересчитывает доступное число: после работы меню открывается снова, если ещё есть что
-- готовить, иначе возврат в главное меню
local function showQuantityMenu(title, prompt, unit_name, max_fn, on_pick)
    local max_count = max_fn()
    if max_count <= 0 then showCookMenu() return end
    local choices = {}
    for _, n in ipairs({ 1, 3, 5 }) do
        if n <= max_count then
            table.insert(choices, { text = n .. " " .. unit_name .. (n > 1 and "s" or ""), count = n })
        end
    end
    table.insert(choices, { text = "All available", count = nil })
    dialogs.showListPrompt(title, prompt .. resultNote(), COLOR_WHITE, withBack(choices), function(_, sel)
        if sel.back then showCookMenu() return end
        last_result = nil
        on_pick(sel.count)
        showQuantityMenu(title, prompt, unit_name, max_fn, on_pick)
    end, showCookMenu)
end

showCookMenu = function()
    local ready_count, fat_count, fish_count = countStock()

    local main_choices = {}
    for _, tier in ipairs(COOK_TIERS) do
        if ready_count >= tier.need then
            table.insert(main_choices, { text = tier.text, action = "cook", mode = tier.mode, need = tier.need })
        end
    end
    if fat_count > 0 then
        table.insert(main_choices, { text = "Render Raw Fat -> Tallow (" .. fat_count .. " available)", action = "render" })
    end
    if fish_count > 0 then
        table.insert(main_choices, { text = "Prepare Raw Fish (" .. fish_count .. " available)", action = "fish" })
    end

    if #main_choices == 0 then
        dialogs.showMessage("Nothing to prepare", "You have no food, raw fat or raw fish to work with." .. resultNote(), COLOR_YELLOW)
        return
    end

    local title = string.format("Campfire (%d ready | %d fat | %d raw fish)", ready_count, fat_count, fish_count)

    dialogs.showListPrompt(title, "Select action:" .. resultNote(), COLOR_WHITE, main_choices, function(_, sel)
        if sel.action == "render" then
            showQuantityMenu("Render Fat", "How much fat to render?", "piece",
                function() return select(2, countStock()) end, renderFat)
        elseif sel.action == "fish" then
            showQuantityMenu("Prepare Fish", "How many fish to clean?", "fish",
                function() return select(3, countStock()) end, prepareRawFish)
        elseif sel.action == "cook" then
            showQuantityMenu("Cook " .. sel.text, "How many meals to prepare?", "meal",
                function() return math.floor((countStock()) / sel.need) end,
                function(n) runCook(sel.mode, n) end)
        end
    end)
end

local function listIngredients()
    local pool = scanItems(adv, isValidIngredient)
    local total = 0
    for _, it in ipairs(pool) do
        local n = it.stack_size or 1
        total = total + n
        print(string.format("%4d x %-12s %s", n, df.item_type[it:getType()] or "?",
            dfhack.df2console(dfhack.items.getDescription(it, 0, true))))
    end
    print(string.format("Ready ingredients: %d units in %d stacks", total, #pool))
end

-- Точка входа: CLI или меню
local MODES = { auto = true, lavish = true, fine = true, easy = true, single = true, render = true, fish = true, list = true }

local cmd = positionals[1] and string.lower(positionals[1])
if not cmd then
    showCookMenu()
    return
end
if not MODES[cmd] then
    qerror("Unknown mode '" .. cmd .. "'. See adv_cook -h")
end

local count = 1
if positionals[2] then
    if string.lower(positionals[2]) == "all" then
        count = nil
    else
        count = argparse.positiveInt(positionals[2], 'count')
    end
end

if cmd == "list" then
    listIngredients()
elseif cmd == "render" then
    renderFat(count)
elseif cmd == "fish" then
    prepareRawFish(count)
else
    runCook(cmd, count)
end
