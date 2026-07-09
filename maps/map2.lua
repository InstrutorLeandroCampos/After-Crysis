-- Mapa 2: layout diferente, mais aberto, sem porta - so pra provar que o
-- sistema carrega qualquer arquivo de mapa (tamanho e conteudo variam livremente).
return {
    name = "Mapa 2 - Area Aberta",

    legend = {
        ["#"] = { type = "wall" },
        ["."] = { type = "floor" },
        ["P"] = { type = "playerstart" },
        ["C"] = { type = "savepoint" },
        ["a"] = { type = "pickup", itemId = "ammo", qty = 3 },
        ["g"] = { type = "pickup", itemId = "herb_green", qty = 1 },
        ["y"] = { type = "pickup", itemId = "herb_yellow", qty = 1 },
        ["r"] = { type = "pickup", itemId = "herb_red", qty = 1 },
        ["B"] = { type = "teleport", targetMap = "maps.map1", targetCol = 14, targetRow = 4 },
        ["Z"] = { type = "enemy", enemyType = "zombie" },
    },

    -- B leva de volta pro mapa 1, perto de onde o teleporte de la deixa o player
    tiles = {
        "################",
        "#..............#",
        "#.P....a....g..#",
        "#.......B......#",
        "#..............#",
        "#......y.......#",
        "#..............#",
        "#..r...........#",
        "#..........Z...#",
        "#....C......a..#",
        "#..............#",
        "################",
    },
}
