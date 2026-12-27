-- What the client for Latin America calls by another name than the one for Spain. The rest is in esES.lua, which is
-- loaded before this file.

if GetLocale() ~= "esMX" then return end

local _, ns = ...

ns.Translate({
    TAG_DUNGEON = "(Calabozo)",
    TIP_ELVEN_GEMS = "Ponte las Gafas de caza de gemas: muestran en el minimapa las gemas que hay frente a la costa.",

    CLEANUP_BELOW = "%d más abajo, usa la rueda del mouse",
    CLEANUP_ABOVE = "Hay más arriba, usa la rueda del mouse",

    DUNGEON_MEASURED = "El tiempo está medido en tus propios calabozos.",
    DUNGEON_ASSUMED = "El tiempo es una estimación (una hora adentro) hasta que hagas un calabozo con QuestKompas.",
    DUNGEONS_HEADER = "Calabozos para los que tienes misiones:",
    DUNGEONS_NONE = "No tienes misiones de calabozo, ni hay ninguna por aceptar ahora mismo.",

    GROUP_TT_HOST = "Todos siguen la misma ruta, y se planea en tu computadora."
        .. " Primero van las misiones que más les hacen falta a todos.",
    GROUP_TT_GUEST = "Todos siguen la misma ruta, planeada en la computadora de %s."
        .. " Primero van las misiones que más les hacen falta a todos.",
    GROUP_TT_ALONE = "Las misiones que tienen los dos van primero en tu ruta."
        .. " Con QuestKompas en ambos lados compartirían una sola ruta.",

    STATUS_NO_POSITION = "Aquí no se puede leer tu posición (por ejemplo, en una instancia).",

    OPT_SECTION_COMPANY = "Clases, calabozos y amigos",
    OPT_ITEMBUTTON_TT = "Muestra un botón junto a la flecha cuando el siguiente paso requiere usar un objeto. También está "
        .. "cuando la ruta quiere que uses tu piedra de hogar. Puedes darle una tecla en Teclado, QuestKompas.",
    OPT_TARGETBUTTON_TT = "Muestra un botón junto a la flecha que fija como objetivo la criatura más cercana que pide la "
        .. "misión, o la persona con la que tienes que hablar. Aparece cuando te acercas. Puedes darle una tecla en "
        .. "Teclado, QuestKompas.",
    OPT_DUNGEONS = "Sugerir calabozos",
    OPT_DUNGEONS_TT = "Avisa cuando tienes tantas misiones para un calabozo que ir compensa tanto como seguir subiendo a "
        .. "solas, y deja que la ruta recoja las últimas.",
    OPT_HIDEININSTANCE = "Ocultar en instancias",
    OPT_HIDEININSTANCE_TT = "Oculta la ventana y la flecha en calabozos y bandas, donde no hay sugerencias.",
    OPT_LOGINMESSAGE_TT = "Escribe en el chat la versión y los comandos más útiles al conectarte.",
})

for index, line in ipairs(ns.L.CMD_HELP) do
    ns.L.CMD_HELP[index] = line:gsub("las mazmorras", "los calabozos"):gsub("para las que", "para los que")
end
