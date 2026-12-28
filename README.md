# N O F A M E Loot Council

Guía rápida para el raid leader de WoW Forever. Instala el fork en tu equipo y en el de quienes votan en el council. El resto de los raiders puede seguir usando RCLootCouncil oficial.

## 1. Instala el addon

1. Cierra WoW y descomprime el ZIP de NOFAME.
2. Abre `World of Warcraft\_forever_\Interface\AddOns`. Si ya hay una carpeta `RCLootCouncil`, muévela fuera de `AddOns` como copia de seguridad.
3. Copia la carpeta `RCLootCouncil` del ZIP a `AddOns`, con ese mismo nombre. Deja la carpeta `tools` donde descomprimiste el ZIP. Si usas un gestor de addons, desactiva la actualización automática de RCLootCouncil.
4. Abre WoW y comprueba que **N O F A M E Loot Council** está activado en **AddOns**.

## 2. Prueba que funciona

Fuera de grupo y de combate, escribe `/rc demo` y pulsa **Start**. Verás varios candidatos simulados, puntuaciones y un **BiS** marcado. Pulsa **Abort** para salir.

## 3. Carga los datos de Warcraft Logs

**Solo la primera vez.** Instala [Python 3.8 o posterior](https://www.python.org/downloads/) y crea un cliente en [Warcraft Logs](https://www.warcraftlogs.com/api/clients/). En `tools\wcl_sync`, copia `.env.example` a un fichero llamado `.env`. Rellena `WCL_CLIENT_ID` y `WCL_CLIENT_SECRET` con tus credenciales y guarda ese fichero en tu equipo.

**Antes de la raid.** Ejecuta `tools\wcl_sync\sync.bat`. Cuando diga *Copied to the clipboard*, abre `/rc guild` en WoW, pulsa **Import**, pega con **Ctrl+V** y pulsa **Accept**. Si falla el portapapeles, copia todo el texto de `tools\wcl_sync\guild_data.txt`. Si la herramienta se queda esperando por la cuota de Warcraft Logs, déjala abierta para que se reanude.

## 4. Reparte el botín en raid

1. Como líder de la banda o **Master Looter**, usa `/rc council` para elegir quién vota. Si WoW te pregunta si quieres usar el addon para la raid, pulsa **Yes**.
2. Cuando aparezca la ventana de sesión de botín, pulsa **Start**. El addon comparte los datos con el council. Puedes reenviarlos con `/rc guild` → **Share**.
3. Los raiders pulsan **Interested** o **Pass**. El council revisa **Recommended** y el responsable entrega el objeto con **Award**.

Basado en [RCLootCouncil de Potdisc](https://github.com/evil-morfar/RCLootCouncil2).

## Para preparar el ZIP

Desde la raíz del repositorio, ejecuta `py -3 tools\build_forever.py`. Encontrarás `NOFAME-Loot-Council-Forever.zip` en `dist`.

Consulta la [guía de referencia y configuración](docs/NOFAME.md) para ajustar la puntuación y resolver problemas.
