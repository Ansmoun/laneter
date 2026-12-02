-- links.lua: deteccion y apertura de URLs en el texto del
-- terminal. La deteccion opera sobre el texto plano de una fila
-- (una celda por codepoint), asi sirve igual para la pantalla
-- viva que para el scrollback. La apertura usa xdg-open; no hay
-- lista de navegadores: en Void xdg-open resuelve el predeterminado.

local M = {}

-- El cuerpo del URL acepta los caracteres que los navegadores
-- toleran. La puntuacion final colgante ("https://x.com/,") se
-- recorta: en un prompt casi siempre es sintaxis, no parte del URL.
local PATS = {
    "https?://[%w%-._~:/?#%[%]@!$&'*+,;=%%]+",
    "www%.[%w%-._~:/?%%#&=+]+",
}

local function count_cp(s)
    local n = 0
    for i = 1, #s do
        local b = s:byte(i)
        if b < 0x80 or b >= 0xC0 then n = n + 1 end
    end
    return n
end

local function trim_tail(s)
    return (s:gsub("[.,;:!?%)]'+]+$", ""))
end

-- Devuelve { url =, col =, len = } si la columna (en celdas,
-- 0-based) cae dentro de un URL de la fila; nil si no.
function M.in_line(text, col)
    if not text or text == "" or col == nil then return nil end
    for _, pat in ipairs(PATS) do
        local init = 1
        while true do
            local s, e = text:find(pat, init)
            if not s then break end
            local url = trim_tail(text:sub(s, e))
            local len = #url
            init = e + 1
            if len > 0 then
                local cell0 = count_cp(text:sub(1, s - 1))
                local cell_len = count_cp(url)
                if col >= cell0 and col < cell0 + cell_len then
                    return { url = url, col = cell0, len = cell_len }
                end
            end
        end
    end
    return nil
end

-- Codigo de color hex (#RRGGBB o #RGB) bajo la columna col.
-- La frontera %f[%X] evita machea dentro de una corrida hex mas
-- larga (p.ej. #AABBCCDD). Primero se intenta 6 digitos: si cayo
-- dentro de uno, el match de 3 no dispara. Devuelve
-- { col =, len =, hex =, color = {r,g,b} } o nil.
local PAT_HEX6 = "#(%x%x%x%x%x%x)%f[%X]"
local PAT_HEX3 = "#(%x%x%x)%f[%X]"

local function hex_decode(hex)
    local r, g, b
    if #hex == 6 then
        r = tonumber(hex:sub(1, 2), 16)
        g = tonumber(hex:sub(3, 4), 16)
        b = tonumber(hex:sub(5, 6), 16)
    else
        r = tonumber(hex:sub(1, 1), 16) * 17
        g = tonumber(hex:sub(2, 2), 16) * 17
        b = tonumber(hex:sub(3, 3), 16) * 17
    end
    if not r or not g or not b then return nil end
    return { r, g, b }
end

function M.color_in_line(text, col)
    if not text or text == "" or col == nil then return nil end
    for _, pat in ipairs({ PAT_HEX6, PAT_HEX3 }) do
        local init = 1
        while true do
            local s, e, hex = text:find(pat, init)
            if not s then break end
            init = e + 1
            local rgb = hex_decode(hex:lower())
            if rgb then
                local cell0 = count_cp(text:sub(1, s - 1))
                local cell_len = count_cp(text:sub(s, e))
                if col >= cell0 and col < cell0 + cell_len then
                    return { col = cell0, len = cell_len,
                             hex = "#" .. hex:lower(), color = rgb }
                end
            end
        end
    end
    return nil
end

-- xdg-open desacoplado del terminal. Las comillas simples del URL
-- se escapan para no romper el shell.
function M.open(url)
    if not url or url == "" then return end
    local safe = url:gsub("'", "'\\''")
    os.execute(string.format(
        "xdg-open '%s' >/dev/null 2>&1 &", safe))
end

return M
