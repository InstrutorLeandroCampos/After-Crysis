-- Mapa 1: matriz bidimensional de tiles (cada string e uma linha, cada caractere uma coluna).
-- O legend mapeia cada caractere para um tipo de tile/entidade.
return {
    name = "Mapa 1 - Posto Avancado",

    legend = {
        ["#"] = { type = "wall" },
        ["."] = { type = "floor" },
        ["D"] = { type = "door", requiresKey = "key_map1" },
        ["P"] = { type = "playerstart" },
        ["N"] = { type = "npc", name = "Guarda", tree = "npc_guard", color = { 0.6, 0.3, 0.85 } },
        ["C"] = { type = "savepoint" },
        ["a"] = { type = "pickup", itemId = "ammo", qty = 2 },
        ["g"] = { type = "pickup", itemId = "herb_green", qty = 1 },
        ["y"] = { type = "pickup", itemId = "herb_yellow", qty = 1 },
        ["r"] = { type = "pickup", itemId = "herb_red", qty = 1 },
        ["k"] = { type = "pickup", itemId = "key_map1", qty = 1 },
        ["s"] = { type = "pickup", itemId = "save_card", qty = 1 },
        ["T"] = { type = "teleport", targetMap = "maps.map2", targetCol = 7, targetRow = 3 },
        ["Z"] = { type = "enemy", enemyType = "zombie" },
        ["X"] = { type = "enemy", enemyType = "crawler" },
    },

    -- sala A (esquerda) fica separada da sala B (direita) por uma parede com uma porta (D)
    -- a chave da porta (k) fica na sala A, entao a sala B so e acessivel depois de acha-la
    -- o teleporte (T) fica no fundo da sala B e leva pro mapa 2
    -- um zumbi (Z) guarda a sala B, um rastejante (X) vagueia pela sala A
    tiles = {
        "####################",
        "#........#.........#",
        "#.P..C.a.#.........#",
        "#..N.....#..a......#",
        "#........#.....T...#",
        "#.g......#....y....#",
        "#...X....#.........#",
        "#........D.........#",
        "#........#......r..#",
        "#.k......#.........#",
        "#......s.#..a......#",
        "#........#...Z.....#",
        "#........#.........#",
        "####################",
    },
}
