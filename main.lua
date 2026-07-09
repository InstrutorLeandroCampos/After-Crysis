local TILE = 32
local VIEW_COLS, VIEW_ROWS = 25, 18 -- tiles visiveis na janela
local SCREEN_W, SCREEN_H = VIEW_COLS * TILE, VIEW_ROWS * TILE
local GRID_W, GRID_H = 20, 14 -- definido de verdade por loadMap() ao carregar um mapa
local MOVE_SPEED = 6 -- tiles per second
local BULLET_SPEED = 12 -- tiles per second
local FIRE_COOLDOWN = 0.35 -- seconds between shots
local BULLET_DAMAGE = 15
local MAG_SIZE = 8 -- balas por pente
local STARTING_SPARE_MAGS = 2 -- pentes reserva ao iniciar
local RELOAD_TIME = 1.2 -- seconds
local BASE_MAX_HP = 100

local INV_COLS, INV_ROWS = 5, 4
local INV_SLOTS = INV_COLS * INV_ROWS
local SLOT_SIZE = 48
local SLOT_PAD = 8
local CONTEXT_OPTION_H = 24
local CONTEXT_W = 130

local DIRS = {
    up = { 0, -1 },
    down = { 0, 1 },
    left = { -1, 0 },
    right = { 1, 0 },
}

local ITEM_DEFS = {
    ammo = { name = "Pente de Municao", color = { 0.2, 0.5, 1 }, maxStack = 99 },
    herb_green = { name = "Erva Verde", color = { 0.2, 0.85, 0.2 }, maxStack = 99 },
    herb_yellow = { name = "Erva Amarela", color = { 0.95, 0.85, 0.15 }, maxStack = 99 },
    herb_red = { name = "Erva Vermelha", color = { 0.85, 0.15, 0.15 }, maxStack = 99 },
    herb_gr = { name = "Erva Verde+Vermelha", color = { 0.75, 0.35, 0.15 }, maxStack = 99 },
    herb_gy = { name = "Erva Verde+Amarela", color = { 0.6, 0.85, 0.15 }, maxStack = 99 },
    save_card = { name = "Cartao de Save", color = { 0.9, 0.9, 0.95 }, maxStack = 5 },
    key_map1 = { name = "Chave do Mapa 1", color = { 0.95, 0.8, 0.1 }, maxStack = 5 },
}

-- cura aplicada ao usar cada erva (vermelha sozinha nao cura, so serve pra combinar)
local HERB_HEAL = {
    herb_green = 20,
    herb_yellow = 0,
    herb_red = 0,
    herb_gr = 60,
    herb_gy = 0, -- cura total, tratado a parte em useItem
}

-- aumento permanente de vida maxima ao usar
local HERB_MAXHP_BOOST = {
    herb_yellow = 20,
    herb_gy = 20,
}

-- receitas de combinacao: chave = itemIds ordenados alfabeticamente e unidos por "|"
local HERB_RECIPES = {
    ["herb_green|herb_red"] = "herb_gr",
    ["herb_green|herb_yellow"] = "herb_gy",
}

local ENEMY_DEFS = {
    zombie = { name = "Zumbi", color = { 0.45, 0.55, 0.3 }, hp = 30, speed = 2, damage = 10, moveCooldown = 0.6, detectRadius = 6 },
    crawler = { name = "Rastejante", color = { 0.6, 0.15, 0.15 }, hp = 15, speed = 4, damage = 6, moveCooldown = 0.3, detectRadius = 8 },
}

local player = {
    col = 5,
    row = 5,
    x = 0, y = 0,       -- current pixel position (top-left)
    targetX = 0, targetY = 0,
    moving = false,
    facing = "down",
    hp = BASE_MAX_HP,
    maxHp = BASE_MAX_HP,
    alive = true,
    ammoInMag = MAG_SIZE,
    fireCooldown = 0,
    reloading = false,
    reloadTimer = 0,
}

local bullets = {}
local inventory = {} -- slot index (1..INV_SLOTS) -> { itemId = , qty = } or nil
local inventoryOpen = false
local contextMenu = nil -- { slotIndex = , x = , y = , options = {...} }
local pendingCombine = nil -- slot index waiting for a second click to combine
local statusMessage = nil -- mensagem transitoria de feedback (ex: "Jogo salvo.")
local statusMessageTimer = 0
local showMessage -- definida na secao de save, usada antes por useItem
local loadMap -- definida na secao de mapas, usada antes por teleportTo

-- pickups, npcs, saveStations, walls e doors sao todos preenchidos por loadMap()
-- a partir de um arquivo de mapa (ver maps/map1.lua e maps/map2.lua)
local pickups = {}
local npcs = {}
local saveStations = {}
local walls = {} -- hash set "col,row" -> true, para colisao O(1)
local wallList = {} -- lista de {col=, row=} so para desenhar
local doors = {} -- hash set "col,row" -> { col=, row=, requiresKey=, locked= }
local doorList = {} -- lista das mesmas portas, so para desenhar
local teleporters = {} -- hash set "col,row" -> { col=, row=, targetMap=, targetCol=, targetRow= }
local teleporterList = {} -- lista dos mesmos teleportes, so para desenhar
local enemies = {} -- lista de inimigos vivos no mapa atual

local function gridToPixel(col, row)
    return col * TILE, row * TILE
end

-- cria a instancia "runtime" de um inimigo a partir do tipo (ENEMY_DEFS) e posicao
local function makeEnemy(enemyType, col, row, hp)
    local edef = ENEMY_DEFS[enemyType]
    local ex, ey = gridToPixel(col, row)
    return {
        col = col, row = row,
        x = ex, y = ey,
        targetX = ex, targetY = ey,
        moving = false,
        enemyType = enemyType,
        hp = hp or edef.hp,
        maxHp = edef.hp,
        speed = edef.speed,
        damage = edef.damage,
        moveCooldown = edef.moveCooldown,
        moveTimer = edef.moveCooldown,
        detectRadius = edef.detectRadius,
    }
end

local function isWallAt(col, row)
    return walls[col .. "," .. row] == true
end

local function isNpcAt(col, row)
    for _, n in ipairs(npcs) do
        if n.col == col and n.row == row then return true end
    end
    return false
end

local function isSaveStationAt(col, row)
    for _, s in ipairs(saveStations) do
        if s.col == col and s.row == row then return true end
    end
    return false
end

local function isDoorBlockingAt(col, row)
    local door = doors[col .. "," .. row]
    return door ~= nil and door.locked
end

local function isEnemyAt(col, row)
    for _, e in ipairs(enemies) do
        if e.col == col and e.row == row then return true end
    end
    return false
end

local function addItemToInventory(itemId, qty)
    local def = ITEM_DEFS[itemId]
    if not def then return end

    for i = 1, INV_SLOTS do
        local slot = inventory[i]
        if slot and slot.itemId == itemId and slot.qty < def.maxStack then
            local space = def.maxStack - slot.qty
            local add = math.min(space, qty)
            slot.qty = slot.qty + add
            qty = qty - add
            if qty <= 0 then return end
        end
    end

    for i = 1, INV_SLOTS do
        if not inventory[i] then
            local add = math.min(def.maxStack, qty)
            inventory[i] = { itemId = itemId, qty = add }
            qty = qty - add
            if qty <= 0 then return end
        end
    end
    -- inventario cheio: qualquer sobra e descartada
end

local function hasItem(itemId)
    for i = 1, INV_SLOTS do
        local slot = inventory[i]
        if slot and slot.itemId == itemId and slot.qty > 0 then return true end
    end
    return false
end

local function consumeItem(itemId, amount)
    for i = 1, INV_SLOTS do
        local slot = inventory[i]
        if slot and slot.itemId == itemId then
            local take = math.min(slot.qty, amount)
            slot.qty = slot.qty - take
            amount = amount - take
            if slot.qty <= 0 then inventory[i] = nil end
            if amount <= 0 then return end
        end
    end
end

local function checkPickupAt(col, row)
    for i = #pickups, 1, -1 do
        local p = pickups[i]
        if p.col == col and p.row == row then
            addItemToInventory(p.itemId, p.qty)
            table.remove(pickups, i)
        end
    end
end

-- carrega o mapa de destino e posiciona o player no ponto de chegada do teleporte
local function teleportTo(targetMap, targetCol, targetRow)
    loadMap(require(targetMap))
    player.col, player.row = targetCol, targetRow
    player.x, player.y = gridToPixel(player.col, player.row)
    player.targetX, player.targetY = player.x, player.y
    showMessage("Teletransportado.")
end

local function checkTeleportAt(col, row)
    local t = teleporters[col .. "," .. row]
    if t then
        teleportTo(t.targetMap, t.targetCol, t.targetRow)
    end
end

local function tryMove(dcol, drow)
    if player.moving then return end

    local newCol = player.col + dcol
    local newRow = player.row + drow

    if newCol < 0 or newCol >= GRID_W or newRow < 0 or newRow >= GRID_H then
        return
    end

    local door = doors[newCol .. "," .. newRow]
    if door and door.locked then
        if hasItem(door.requiresKey) then
            consumeItem(door.requiresKey, 1)
            door.locked = false
            showMessage("Porta destrancada!")
        else
            showMessage("Porta trancada. Precisa de uma chave.")
        end
        return
    end

    if isWallAt(newCol, newRow) or isNpcAt(newCol, newRow) or isSaveStationAt(newCol, newRow) then
        return
    end

    player.col, player.row = newCol, newRow
    player.targetX, player.targetY = gridToPixel(newCol, newRow)
    player.moving = true
    checkPickupAt(newCol, newRow)
    checkTeleportAt(newCol, newRow)
end

local function countSpareMags()
    local total = 0
    for i = 1, INV_SLOTS do
        local slot = inventory[i]
        if slot and slot.itemId == "ammo" then
            total = total + slot.qty
        end
    end
    return total
end

-- consome um pente reserva do slot indicado e comeca a troca de pente
local function startReloadFromSlot(slotIndex)
    if not player.alive or player.reloading or player.ammoInMag >= MAG_SIZE then return end

    local item = inventory[slotIndex]
    if not item or item.itemId ~= "ammo" or item.qty <= 0 then return end

    item.qty = item.qty - 1
    if item.qty <= 0 then inventory[slotIndex] = nil end

    player.reloading = true
    player.reloadTimer = RELOAD_TIME
end

local function reload()
    if not player.alive or player.reloading or player.ammoInMag >= MAG_SIZE then return end

    for i = 1, INV_SLOTS do
        local slot = inventory[i]
        if slot and slot.itemId == "ammo" and slot.qty > 0 then
            startReloadFromSlot(i)
            return
        end
    end
end

local function shoot()
    if not player.alive or player.reloading or player.fireCooldown > 0 then return end

    if player.ammoInMag <= 0 then
        reload()
        return
    end

    player.ammoInMag = player.ammoInMag - 1
    player.fireCooldown = FIRE_COOLDOWN

    local dir = DIRS[player.facing]
    local centerX = player.x + TILE / 2
    local centerY = player.y + TILE / 2

    table.insert(bullets, {
        x = centerX,
        y = centerY,
        dx = dir[1],
        dy = dir[2],
    })
end

local function damagePlayer(amount)
    if not player.alive then return end

    player.hp = math.max(0, player.hp - amount)
    if player.hp <= 0 then
        player.alive = false
    end
end

-- IA simples: persegue o player se estiver dentro do alcance, senao vagueia as vezes.
-- ataca em vez de mover quando o proximo passo cairia em cima do player.
local function enemyDecideMove(e)
    local dcol = player.col - e.col
    local drow = player.row - e.row
    local dist = math.abs(dcol) + math.abs(drow)

    local stepCol, stepRow = 0, 0

    if dist <= e.detectRadius and dist > 0 then
        if math.abs(dcol) >= math.abs(drow) then
            stepCol = dcol > 0 and 1 or -1
        else
            stepRow = drow > 0 and 1 or -1
        end
    elseif math.random() < 0.3 then
        local dirs = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
        local d = dirs[math.random(#dirs)]
        stepCol, stepRow = d[1], d[2]
    else
        return
    end

    local newCol, newRow = e.col + stepCol, e.row + stepRow

    if newCol == player.col and newRow == player.row then
        damagePlayer(e.damage)
        return
    end

    if newCol < 0 or newCol >= GRID_W or newRow < 0 or newRow >= GRID_H then return end
    if isWallAt(newCol, newRow) or isDoorBlockingAt(newCol, newRow) or isNpcAt(newCol, newRow)
        or isSaveStationAt(newCol, newRow) or isEnemyAt(newCol, newRow) then
        return
    end

    e.col, e.row = newCol, newRow
    e.targetX, e.targetY = gridToPixel(newCol, newRow)
    e.moving = true
end

local function updateEnemies(dt)
    for _, e in ipairs(enemies) do
        if e.moving then
            local speed = e.speed * TILE
            local dx = e.targetX - e.x
            local dy = e.targetY - e.y
            local dist = math.sqrt(dx * dx + dy * dy)
            local step = speed * dt

            if dist <= step then
                e.x, e.y = e.targetX, e.targetY
                e.moving = false
            else
                e.x = e.x + (dx / dist) * step
                e.y = e.y + (dy / dist) * step
            end
        else
            e.moveTimer = e.moveTimer - dt
            if e.moveTimer <= 0 then
                e.moveTimer = e.moveCooldown
                enemyDecideMove(e)
            end
        end
    end
end

local function clamp(value, lo, hi)
    if value < lo then return lo end
    if value > hi then return hi end
    return value
end

-- camera centralizada no player, travada nas bordas do mundo
local function getCamera()
    local worldW, worldH = GRID_W * TILE, GRID_H * TILE
    local camX = player.x + TILE / 2 - SCREEN_W / 2
    local camY = player.y + TILE / 2 - SCREEN_H / 2
    camX = clamp(camX, 0, math.max(0, worldW - SCREEN_W))
    camY = clamp(camY, 0, math.max(0, worldH - SCREEN_H))
    return camX, camY
end

-- ===== iluminacao: mapa escuro + brilho radial ao redor de fontes de luz =====

local AMBIENT_LIGHT = { 0.10, 0.10, 0.14 } -- cor do que fica fora do alcance de qualquer luz
local LIGHT_IMAGE_SIZE = 128
local lightCanvas
local lightImage

-- gera uma vez uma textura circular com alpha caindo do centro pra borda (luz radial)
local function createLightImage(size)
    local imageData = love.image.newImageData(size, size)
    local cx, cy = size / 2, size / 2
    local maxDist = size / 2

    imageData:mapPixel(function(x, y)
        local dx, dy = x - cx, y - cy
        local dist = math.sqrt(dx * dx + dy * dy)
        local a = math.max(0, 1 - dist / maxDist)
        return 1, 1, 1, a * a -- queda quadratica: centro bem aceso, borda suave
    end)

    return love.graphics.newImage(imageData)
end

-- fontes de luz: o player sempre ilumina ao redor de si; computadores e teleportes tambem brilham
local function getLights()
    local lights = {
        { x = player.x + TILE / 2, y = player.y + TILE / 2, radius = TILE * 4.5, color = { 1, 0.95, 0.8 } },
    }

    for _, s in ipairs(saveStations) do
        local sx, sy = gridToPixel(s.col, s.row)
        table.insert(lights, { x = sx + TILE / 2, y = sy + TILE / 2, radius = TILE * 2.2, color = { 0.3, 0.8, 0.9 } })
    end

    for _, t in ipairs(teleporterList) do
        local tx, ty = gridToPixel(t.col, t.row)
        table.insert(lights, { x = tx + TILE / 2, y = ty + TILE / 2, radius = TILE * 2.2, color = { 0.7, 0.3, 0.9 } })
    end

    return lights
end

-- desenha o "mapa de luz" num canvas separado: escuro ambiente + luzes somadas por cima
local function drawLighting(camX, camY)
    love.graphics.setCanvas(lightCanvas)
    love.graphics.clear(AMBIENT_LIGHT[1], AMBIENT_LIGHT[2], AMBIENT_LIGHT[3], 1)

    love.graphics.push()
    love.graphics.translate(-camX, -camY)
    love.graphics.setBlendMode("add")

    for _, light in ipairs(getLights()) do
        local r = light.radius
        local scale = (r * 2) / LIGHT_IMAGE_SIZE
        love.graphics.setColor(light.color[1], light.color[2], light.color[3], 1)
        love.graphics.draw(lightImage, light.x - r, light.y - r, 0, scale, scale)
    end

    love.graphics.setBlendMode("alpha")
    love.graphics.pop()
    love.graphics.setCanvas()
end

-- ===== inventario: geometria e acoes =====

local function getSlotRect(index)
    local col = (index - 1) % INV_COLS
    local row = math.floor((index - 1) / INV_COLS)
    local gridW = INV_COLS * (SLOT_SIZE + SLOT_PAD) + SLOT_PAD
    local gridH = INV_ROWS * (SLOT_SIZE + SLOT_PAD) + SLOT_PAD
    local originX = (SCREEN_W - gridW) / 2
    local originY = (SCREEN_H - gridH) / 2
    local x = originX + SLOT_PAD + col * (SLOT_SIZE + SLOT_PAD)
    local y = originY + SLOT_PAD + row * (SLOT_SIZE + SLOT_PAD)
    return x, y, SLOT_SIZE, SLOT_SIZE
end

local function hitTestSlot(mx, my)
    for i = 1, INV_SLOTS do
        local x, y, w, h = getSlotRect(i)
        if mx >= x and mx <= x + w and my >= y and my <= y + h then
            return i
        end
    end
    return nil
end

local function getContextMenuRect()
    if not contextMenu then return nil end
    local h = #contextMenu.options * CONTEXT_OPTION_H
    local x = math.min(contextMenu.x, SCREEN_W - CONTEXT_W - 4)
    local y = math.min(contextMenu.y, SCREEN_H - h - 4)
    return x, y, CONTEXT_W, h
end

local function hitTestContextMenu(mx, my)
    if not contextMenu then return nil end
    local x, y, w, h = getContextMenuRect()
    if mx < x or mx > x + w or my < y or my > y + h then return nil end
    local idx = math.floor((my - y) / CONTEXT_OPTION_H) + 1
    if idx >= 1 and idx <= #contextMenu.options then return idx end
    return nil
end

local function useItem(slotIndex)
    local item = inventory[slotIndex]
    if not item then return end

    if item.itemId == "ammo" then
        startReloadFromSlot(slotIndex)
    elseif item.itemId == "save_card" then
        showMessage("Va ate um computador e aperte E para salvar.")
    elseif item.itemId == "key_map1" then
        showMessage("Leve essa chave ate a porta trancada.")
    elseif HERB_HEAL[item.itemId] ~= nil then
        local boost = HERB_MAXHP_BOOST[item.itemId]
        if boost then
            player.maxHp = player.maxHp + boost
        end

        if item.itemId == "herb_gy" then
            player.hp = player.maxHp -- cura completa
        else
            local heal = HERB_HEAL[item.itemId]
            if heal > 0 then
                player.hp = math.min(player.maxHp, player.hp + heal)
            end
        end

        item.qty = item.qty - 1
        if item.qty <= 0 then inventory[slotIndex] = nil end
    end
end

local function combineSlots(a, b)
    local itemA, itemB = inventory[a], inventory[b]
    if not itemA or not itemB then return end

    if itemA.itemId == itemB.itemId then
        local def = ITEM_DEFS[itemA.itemId]
        local total = itemA.qty + itemB.qty
        local capped = math.min(total, def.maxStack)
        itemB.qty = capped
        local leftover = total - capped

        if leftover > 0 then
            itemA.qty = leftover
        else
            inventory[a] = nil
        end
        return
    end

    local key
    if itemA.itemId < itemB.itemId then
        key = itemA.itemId .. "|" .. itemB.itemId
    else
        key = itemB.itemId .. "|" .. itemA.itemId
    end

    local resultId = HERB_RECIPES[key]
    if not resultId then return end -- combinacao sem receita, nao faz nada

    itemA.qty = itemA.qty - 1
    itemB.qty = itemB.qty - 1
    if itemA.qty <= 0 then inventory[a] = nil end
    if itemB.qty <= 0 then inventory[b] = nil end

    addItemToInventory(resultId, 1)
end

local function handleContextAction(slotIndex, action)
    if action == "Usar" then
        useItem(slotIndex)
    elseif action == "Combinar" then
        pendingCombine = slotIndex
    elseif action == "Descartar" then
        inventory[slotIndex] = nil
    end
end

local function drawInventory()
    love.graphics.setColor(0, 0, 0, 0.6)
    love.graphics.rectangle("fill", 0, 0, SCREEN_W, SCREEN_H)

    for i = 1, INV_SLOTS do
        local x, y, w, h = getSlotRect(i)
        love.graphics.setColor(0.25, 0.25, 0.25)
        love.graphics.rectangle("fill", x, y, w, h)
        love.graphics.setColor(0.6, 0.6, 0.6)
        love.graphics.rectangle("line", x, y, w, h)

        local item = inventory[i]
        if item then
            local def = ITEM_DEFS[item.itemId]
            love.graphics.setColor(def.color[1], def.color[2], def.color[3])
            love.graphics.rectangle("fill", x + 8, y + 8, w - 16, h - 16)
            love.graphics.setColor(1, 1, 1)
            love.graphics.print(item.qty, x + 4, y + h - 18)
        end

        if pendingCombine == i then
            love.graphics.setColor(1, 1, 1)
            love.graphics.rectangle("line", x - 2, y - 2, w + 4, h + 4)
        end
    end

    love.graphics.setColor(1, 1, 1)
    love.graphics.print("Inventario  (I fecha, clique num item)", 8, 8)

    if pendingCombine then
        love.graphics.print("Selecione outro item para combinar (ESC/botao direito cancela)", 8, 24)
    end

    if contextMenu then
        local x, y, w, h = getContextMenuRect()
        love.graphics.setColor(0.1, 0.1, 0.1)
        love.graphics.rectangle("fill", x, y, w, h)
        love.graphics.setColor(1, 1, 1)
        love.graphics.rectangle("line", x, y, w, h)

        for idx, label in ipairs(contextMenu.options) do
            local oy = y + (idx - 1) * CONTEXT_OPTION_H
            love.graphics.print(label, x + 8, oy + 4)
        end
    end
end

-- ===== dialogo: eventos de script e arvore de decisoes =====

local storyFlags = {}
local currentDialogue = nil -- { tree = , nodeId = }

-- eventos que os nos de dialogo podem disparar (chave = string usada no campo "event" do no)
local EVENTS = {
    give_spare_mag = function()
        addItemToInventory("ammo", 1)
    end,
    give_herb = function()
        addItemToInventory("herb_green", 1)
    end,
    heal_player = function()
        player.hp = math.min(player.maxHp, player.hp + 20)
    end,
    mark_met_guard = function()
        storyFlags.met_guard = true
    end,
}

local DIALOGUE_TREES = {
    npc_guard = {
        -- escolhe o no inicial de acordo com flags de historia (ramificacao por script)
        getStartNode = function()
            if storyFlags.met_guard then return "greet_again" end
            return "start"
        end,

        start = {
            speaker = "Guarda",
            text = "Alto ai! Quem vai la?",
            event = "mark_met_guard",
            choices = {
                { text = "Sou so um sobrevivente.", next = "peaceful" },
                { text = "Isso nao te interessa.", next = "hostile" },
            },
        },
        peaceful = {
            speaker = "Guarda",
            text = "Tudo bem, pode passar. Toma, leva esse pente, vai precisar.",
            event = "give_spare_mag",
            choices = {
                { text = "Valeu.", next = nil },
                { text = "Tem mais alguma coisa por aqui?", next = "hint" },
            },
        },
        hostile = {
            speaker = "Guarda",
            text = "Entao trata de sumir da minha frente.",
            next = nil,
        },
        hint = {
            speaker = "Guarda",
            text = "Vi ervas verdes perto de algumas paredes. Cuidam bem da sua vida.",
            next = nil,
        },
        greet_again = {
            speaker = "Guarda",
            text = "De novo voce. Ainda de pe, hein.",
            choices = {
                { text = "Preciso de outro pente.", next = "give_again" },
                { text = "So passando.", next = nil },
            },
        },
        give_again = {
            speaker = "Guarda",
            text = "So tenho mais um, mas pode ficar.",
            event = "give_spare_mag",
            next = nil,
        },
    },
}

-- muda de no, disparando o evento de script do no de destino (se houver)
local function goToDialogueNode(nodeId)
    if not nodeId then
        currentDialogue = nil
        return
    end

    currentDialogue.nodeId = nodeId
    local node = currentDialogue.tree[nodeId]

    if node and node.event and EVENTS[node.event] then
        EVENTS[node.event]()
    end
end

local function startDialogue(treeId)
    local tree = DIALOGUE_TREES[treeId]
    if not tree then return end

    currentDialogue = { tree = tree }
    local startNode = tree.getStartNode and tree.getStartNode() or "start"
    goToDialogueNode(startNode)
end

local function selectDialogueChoice(index)
    if not currentDialogue then return end
    local node = currentDialogue.tree[currentDialogue.nodeId]
    if not node or not node.choices or not node.choices[index] then return end

    goToDialogueNode(node.choices[index].next)
end

local function advanceDialogue()
    if not currentDialogue then return end
    local node = currentDialogue.tree[currentDialogue.nodeId]
    if not node or node.choices then return end -- so, avanca nos sem escolha

    goToDialogueNode(node.next)
end

local function drawDialogue()
    local node = currentDialogue.tree[currentDialogue.nodeId]
    if not node then
        currentDialogue = nil
        return
    end

    local boxH = 140
    local boxY = SCREEN_H - boxH - 10

    love.graphics.setColor(0, 0, 0, 0.85)
    love.graphics.rectangle("fill", 10, boxY, SCREEN_W - 20, boxH)
    love.graphics.setColor(1, 1, 1)
    love.graphics.rectangle("line", 10, boxY, SCREEN_W - 20, boxH)

    if node.speaker then
        love.graphics.print(node.speaker, 20, boxY + 8)
    end
    love.graphics.printf(node.text, 20, boxY + 28, SCREEN_W - 40)

    if node.choices then
        for idx, choice in ipairs(node.choices) do
            love.graphics.print(idx .. ". " .. choice.text, 20, boxY + 68 + (idx - 1) * 18)
        end
    else
        love.graphics.print("[Z] continuar", 20, boxY + boxH - 22)
    end
end

-- ===== save: cartao de save + computador, persistencia via love.filesystem =====

local SAVE_FILE = "savegame.sav"

function showMessage(text)
    statusMessage = text
    statusMessageTimer = 3
end

-- serializa qualquer valor lua (numero/string/bool/tabela) em codigo lua valido,
-- usando chaves explicitas [k]=v para funcionar mesmo com tabelas com buracos (ex: inventario)
local function serialize(value)
    local t = type(value)

    if t == "number" or t == "boolean" then
        return tostring(value)
    elseif t == "string" then
        return string.format("%q", value)
    elseif t == "table" then
        local parts = {}
        for k, v in pairs(value) do
            local keyStr
            if type(k) == "number" then
                keyStr = "[" .. k .. "]"
            else
                keyStr = "[" .. string.format("%q", k) .. "]"
            end
            table.insert(parts, keyStr .. "=" .. serialize(v))
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end

    return "nil"
end

local function saveGame()
    local enemySnapshot = {}
    for _, e in ipairs(enemies) do
        table.insert(enemySnapshot, { enemyType = e.enemyType, col = e.col, row = e.row, hp = e.hp })
    end

    local data = {
        playerCol = player.col,
        playerRow = player.row,
        hp = player.hp,
        maxHp = player.maxHp,
        ammoInMag = player.ammoInMag,
        inventory = inventory,
        storyFlags = storyFlags,
        pickups = pickups,
        walls = wallList,
        doors = doorList,
        teleporters = teleporterList,
        enemies = enemySnapshot,
    }

    local ok = love.filesystem.write(SAVE_FILE, "return " .. serialize(data))
    return ok == true
end

local function loadGame()
    if not love.filesystem.getInfo(SAVE_FILE) then return false end

    local chunk = love.filesystem.load(SAVE_FILE)
    if not chunk then return false end

    local ok, data = pcall(chunk)
    if not ok or type(data) ~= "table" then return false end

    player.col, player.row = data.playerCol, data.playerRow
    player.x, player.y = gridToPixel(player.col, player.row)
    player.targetX, player.targetY = player.x, player.y
    player.moving = false
    player.hp = data.hp
    player.maxHp = data.maxHp
    player.ammoInMag = data.ammoInMag
    player.alive = player.hp > 0
    player.reloading = false
    player.reloadTimer = 0
    player.fireCooldown = 0

    for i = 1, INV_SLOTS do
        inventory[i] = data.inventory and data.inventory[i] or nil
    end

    storyFlags = data.storyFlags or {}
    pickups = data.pickups or {}

    walls = {}
    wallList = data.walls or {}
    for _, w in ipairs(wallList) do
        walls[w.col .. "," .. w.row] = true
    end

    doors = {}
    doorList = data.doors or {}
    for _, d in ipairs(doorList) do
        doors[d.col .. "," .. d.row] = d
    end

    teleporters = {}
    teleporterList = data.teleporters or {}
    for _, t in ipairs(teleporterList) do
        teleporters[t.col .. "," .. t.row] = t
    end

    enemies = {}
    for _, e in ipairs(data.enemies or {}) do
        table.insert(enemies, makeEnemy(e.enemyType, e.col, e.row, e.hp))
    end

    bullets = {}
    currentDialogue = nil
    inventoryOpen = false
    contextMenu = nil
    pendingCombine = nil

    return true
end

-- cartao de save e um recurso limitado: precisa de 1 unidade no inventario pra salvar
local function attemptSave()
    local cardSlot = nil
    for i = 1, INV_SLOTS do
        local slot = inventory[i]
        if slot and slot.itemId == "save_card" and slot.qty > 0 then
            cardSlot = i
            break
        end
    end

    if not cardSlot then
        showMessage("Sem cartao de save!")
        return
    end

    inventory[cardSlot].qty = inventory[cardSlot].qty - 1
    if inventory[cardSlot].qty <= 0 then inventory[cardSlot] = nil end

    if saveGame() then
        showMessage("Jogo salvo.")
    else
        showMessage("Erro ao salvar!")
    end
end

local function tryLoad()
    if loadGame() then
        showMessage("Jogo carregado.")
    else
        showMessage("Nenhum save encontrado.")
    end
end

local function tryInteract()
    local dir = DIRS[player.facing]
    local targetCol = player.col + dir[1]
    local targetRow = player.row + dir[2]

    for _, n in ipairs(npcs) do
        if n.col == targetCol and n.row == targetRow then
            startDialogue(n.tree)
            return
        end
    end

    for _, s in ipairs(saveStations) do
        if s.col == targetCol and s.row == targetRow then
            attemptSave()
            return
        end
    end
end

-- ===== mapas: carrega uma matriz bidimensional de tiles de um arquivo lua =====
-- cada mapa (ver maps/map1.lua, maps/map2.lua) retorna { legend = {...}, tiles = {...} }
-- onde tiles e uma lista de strings (uma por linha) e legend mapeia cada caractere
-- da string para um tipo de tile/entidade (parede, porta, pickup, npc, ponto de save, spawn)
function loadMap(mapData)
    GRID_W = #mapData.tiles[1]
    GRID_H = #mapData.tiles

    walls = {}
    wallList = {}
    doors = {}
    doorList = {}
    teleporters = {}
    teleporterList = {}
    pickups = {}
    npcs = {}
    saveStations = {}
    enemies = {}

    for row = 1, GRID_H do
        local tileRow = mapData.tiles[row]
        for col = 1, #tileRow do
            local char = tileRow:sub(col, col)
            local def = mapData.legend[char]
            local c, r = col - 1, row - 1 -- coordenadas do jogo comecam em 0

            if def then
                if def.type == "wall" then
                    walls[c .. "," .. r] = true
                    table.insert(wallList, { col = c, row = r })
                elseif def.type == "door" then
                    local doorObj = { col = c, row = r, requiresKey = def.requiresKey, locked = def.locked ~= false }
                    doors[c .. "," .. r] = doorObj
                    table.insert(doorList, doorObj)
                elseif def.type == "pickup" then
                    table.insert(pickups, { col = c, row = r, itemId = def.itemId, qty = def.qty or 1 })
                elseif def.type == "npc" then
                    table.insert(npcs, { col = c, row = r, name = def.name, color = def.color, tree = def.tree })
                elseif def.type == "savepoint" then
                    table.insert(saveStations, { col = c, row = r })
                elseif def.type == "enemy" then
                    table.insert(enemies, makeEnemy(def.enemyType, c, r))
                elseif def.type == "teleport" then
                    local teleportObj = {
                        col = c, row = r,
                        targetMap = def.targetMap,
                        targetCol = def.targetCol,
                        targetRow = def.targetRow,
                    }
                    teleporters[c .. "," .. r] = teleportObj
                    table.insert(teleporterList, teleportObj)
                elseif def.type == "playerstart" then
                    player.col, player.row = c, r
                end
            end
        end
    end

    player.x, player.y = gridToPixel(player.col, player.row)
    player.targetX, player.targetY = player.x, player.y
    player.moving = false
    bullets = {}
    currentDialogue = nil
end

function love.load()
    math.randomseed(os.time())

    love.window.setMode(SCREEN_W, SCREEN_H)
    love.window.setTitle("After Crysis - Grid Prototype")

    loadMap(require("maps.map1"))
    addItemToInventory("ammo", STARTING_SPARE_MAGS)

    lightCanvas = love.graphics.newCanvas(SCREEN_W, SCREEN_H)
    lightImage = createLightImage(LIGHT_IMAGE_SIZE)
end

function love.update(dt)
    if statusMessageTimer > 0 then
        statusMessageTimer = statusMessageTimer - dt
        if statusMessageTimer <= 0 then
            statusMessage = nil
        end
    end

    if player.fireCooldown > 0 then
        player.fireCooldown = player.fireCooldown - dt
    end

    if player.reloading then
        player.reloadTimer = player.reloadTimer - dt
        if player.reloadTimer <= 0 then
            player.reloading = false
            player.ammoInMag = MAG_SIZE
        end
    end

    if player.alive and not inventoryOpen and not currentDialogue then
        if player.moving then
            local speed = MOVE_SPEED * TILE
            local dx = player.targetX - player.x
            local dy = player.targetY - player.y
            local dist = math.sqrt(dx * dx + dy * dy)
            local step = speed * dt

            if dist <= step then
                player.x, player.y = player.targetX, player.targetY
                player.moving = false
            else
                player.x = player.x + (dx / dist) * step
                player.y = player.y + (dy / dist) * step
            end
        else
            local facing = nil
            if love.keyboard.isDown("right") or love.keyboard.isDown("d") then
                facing = "right"
            elseif love.keyboard.isDown("left") or love.keyboard.isDown("a") then
                facing = "left"
            elseif love.keyboard.isDown("down") or love.keyboard.isDown("s") then
                facing = "down"
            elseif love.keyboard.isDown("up") or love.keyboard.isDown("w") then
                facing = "up"
            end

            if facing then
                player.facing = facing
                local dir = DIRS[facing]
                tryMove(dir[1], dir[2])
            end
        end

        updateEnemies(dt)
    end

    for i = #bullets, 1, -1 do
        local b = bullets[i]
        local speed = BULLET_SPEED * TILE
        b.x = b.x + b.dx * speed * dt
        b.y = b.y + b.dy * speed * dt

        local hitEnemy = false

        for j = #enemies, 1, -1 do
            local e = enemies[j]
            if b.x >= e.x and b.x <= e.x + TILE and b.y >= e.y and b.y <= e.y + TILE then
                e.hp = e.hp - BULLET_DAMAGE
                if e.hp <= 0 then
                    if math.random() < 0.4 then
                        table.insert(pickups, { col = e.col, row = e.row, itemId = "ammo", qty = 1 })
                    end
                    table.remove(enemies, j)
                end
                table.remove(bullets, i)
                hitEnemy = true
                break
            end
        end

        if not hitEnemy then
            local bulletCol = math.floor(b.x / TILE)
            local bulletRow = math.floor(b.y / TILE)
            local outOfBounds = b.x < 0 or b.x > GRID_W * TILE or b.y < 0 or b.y > GRID_H * TILE

            if outOfBounds or isWallAt(bulletCol, bulletRow) or isDoorBlockingAt(bulletCol, bulletRow) then
                table.remove(bullets, i)
            end
        end
    end
end

function love.keypressed(key)
    if currentDialogue then
        if key == "escape" then
            currentDialogue = nil
            return
        end

        local node = currentDialogue.tree[currentDialogue.nodeId]
        if node and node.choices then
            local index = tonumber(key)
            if index then
                selectDialogueChoice(index)
            end
        elseif key == "z" or key == "return" or key == "space" then
            advanceDialogue()
        end
        return
    end

    if key == "i" then
        inventoryOpen = not inventoryOpen
        contextMenu = nil
        pendingCombine = nil
        return
    end

    if inventoryOpen then
        if key == "escape" then
            contextMenu = nil
            if pendingCombine then
                pendingCombine = nil
            else
                inventoryOpen = false
            end
        end
        return
    end

    if key == "z" then
        shoot()
    elseif key == "r" then
        reload()
    elseif key == "e" then
        tryInteract()
    elseif key == "l" then
        tryLoad()
    elseif key == "m" then
        -- debug: troca pro mapa 2, so pra provar que o sistema de mapas suporta mais de um arquivo
        loadMap(require("maps.map2"))
        showMessage("Mapa 2 carregado (debug).")
    elseif key == "k" then
        -- debug: simula dano ate existir uma fonte real (inimigos)
        damagePlayer(10)
    end
end

function love.mousepressed(x, y, button)
    if not inventoryOpen then return end

    if button == 2 then
        contextMenu = nil
        pendingCombine = nil
        return
    end

    if button ~= 1 then return end

    if contextMenu then
        local optIndex = hitTestContextMenu(x, y)
        if optIndex then
            handleContextAction(contextMenu.slotIndex, contextMenu.options[optIndex])
        end
        contextMenu = nil
        return
    end

    local slotIndex = hitTestSlot(x, y)
    if not slotIndex then
        pendingCombine = nil
        return
    end

    local item = inventory[slotIndex]

    if pendingCombine then
        if item and slotIndex ~= pendingCombine then
            combineSlots(pendingCombine, slotIndex)
        end
        pendingCombine = nil
        return
    end

    if item then
        contextMenu = { slotIndex = slotIndex, x = x, y = y, options = { "Usar", "Combinar", "Descartar" } }
    end
end

function love.draw()
    local camX, camY = getCamera()

    drawLighting(camX, camY)

    love.graphics.push()
    love.graphics.translate(-camX, -camY)

    love.graphics.setColor(0.15, 0.15, 0.15)
    for x = 0, GRID_W do
        love.graphics.line(x * TILE, 0, x * TILE, GRID_H * TILE)
    end
    for y = 0, GRID_H do
        love.graphics.line(0, y * TILE, GRID_W * TILE, y * TILE)
    end

    love.graphics.setColor(0.35, 0.35, 0.4)
    for _, w in ipairs(wallList) do
        local wx, wy = gridToPixel(w.col, w.row)
        love.graphics.rectangle("fill", wx, wy, TILE, TILE)
    end

    for _, d in ipairs(doorList) do
        local dx, dy = gridToPixel(d.col, d.row)
        if d.locked then
            love.graphics.setColor(0.5, 0.3, 0.1)
            love.graphics.rectangle("fill", dx, dy, TILE, TILE)
        else
            love.graphics.setColor(0.5, 0.3, 0.1)
            love.graphics.rectangle("line", dx + 2, dy + 2, TILE - 4, TILE - 4)
        end
    end

    for _, t in ipairs(teleporterList) do
        local tx, ty = gridToPixel(t.col, t.row)
        local cx, cy = tx + TILE / 2, ty + TILE / 2
        love.graphics.setColor(0.6, 0.2, 0.9)
        love.graphics.circle("fill", cx, cy, TILE / 2 - 3)
        love.graphics.setColor(0.85, 0.6, 1)
        love.graphics.circle("fill", cx, cy, TILE / 4)
    end

    for _, p in ipairs(pickups) do
        local def = ITEM_DEFS[p.itemId]
        love.graphics.setColor(def.color[1], def.color[2], def.color[3])
        local px, py = gridToPixel(p.col, p.row)
        love.graphics.rectangle("fill", px + 9, py + 9, TILE - 18, TILE - 18)
    end

    for _, n in ipairs(npcs) do
        love.graphics.setColor(n.color[1], n.color[2], n.color[3])
        local nx, ny = gridToPixel(n.col, n.row)
        love.graphics.rectangle("fill", nx + 4, ny + 4, TILE - 8, TILE - 8)
    end

    for _, e in ipairs(enemies) do
        local edef = ENEMY_DEFS[e.enemyType]
        love.graphics.setColor(edef.color[1], edef.color[2], edef.color[3])
        love.graphics.rectangle("fill", e.x + 4, e.y + 4, TILE - 8, TILE - 8)

        local hpFrac = e.hp / e.maxHp
        love.graphics.setColor(0.15, 0.15, 0.15)
        love.graphics.rectangle("fill", e.x + 2, e.y - 6, TILE - 4, 4)
        love.graphics.setColor(1 - hpFrac, hpFrac, 0.1)
        love.graphics.rectangle("fill", e.x + 2, e.y - 6, (TILE - 4) * hpFrac, 4)
    end

    for _, s in ipairs(saveStations) do
        local sx, sy = gridToPixel(s.col, s.row)
        love.graphics.setColor(0.3, 0.3, 0.32)
        love.graphics.rectangle("fill", sx + 2, sy + 2, TILE - 4, TILE - 4)
        love.graphics.setColor(0.2, 0.8, 0.9)
        love.graphics.rectangle("fill", sx + 7, sy + 7, TILE - 14, TILE - 18)
    end

    love.graphics.setColor(0.9, 0.3, 0.3)
    love.graphics.rectangle("fill", player.x + 4, player.y + 4, TILE - 8, TILE - 8)

    local dir = DIRS[player.facing]
    local centerX = player.x + TILE / 2
    local centerY = player.y + TILE / 2
    love.graphics.setColor(1, 1, 0.3)
    love.graphics.rectangle("fill", centerX + dir[1] * 10 - 3, centerY + dir[2] * 10 - 3, 6, 6)

    love.graphics.setColor(1, 0.9, 0.2)
    for _, b in ipairs(bullets) do
        love.graphics.circle("fill", b.x, b.y, 4)
    end

    love.graphics.pop()

    love.graphics.setBlendMode("multiply", "premultiplied")
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(lightCanvas, 0, 0)
    love.graphics.setBlendMode("alpha")

    love.graphics.setColor(1, 1, 1)
    love.graphics.print("col: " .. player.col .. "  row: " .. player.row .. "  facing: " .. player.facing, 8, 8)

    -- barra de vida
    local barW, barH = 160, 16
    local hpFrac = player.hp / player.maxHp
    love.graphics.setColor(0.2, 0.2, 0.2)
    love.graphics.rectangle("fill", 8, 28, barW, barH)
    love.graphics.setColor(1 - hpFrac, hpFrac, 0.1)
    love.graphics.rectangle("fill", 8, 28, barW * hpFrac, barH)
    love.graphics.setColor(1, 1, 1)
    love.graphics.rectangle("line", 8, 28, barW, barH)
    love.graphics.print("HP: " .. player.hp .. " / " .. player.maxHp, 12, 46)

    -- municao
    local ammoText = "Pente: " .. player.ammoInMag .. "/" .. MAG_SIZE .. "   Pentes reserva: " .. countSpareMags()
    if player.reloading then
        ammoText = ammoText .. "  (trocando pente...)"
    end
    love.graphics.print(ammoText, 8, 66)
    love.graphics.print("I: inventario   E: interagir   L: load   M: mapa 2 (debug)", 8, 84)

    if statusMessage then
        love.graphics.setColor(1, 1, 0.4)
        love.graphics.printf(statusMessage, 0, 104, SCREEN_W, "center")
    end

    if not player.alive then
        love.graphics.setColor(1, 1, 1)
        love.graphics.printf("GAME OVER", 0, SCREEN_H / 2 - 10, SCREEN_W, "center")
    end

    if inventoryOpen then
        drawInventory()
    end

    if currentDialogue then
        drawDialogue()
    end
end
