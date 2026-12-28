# NOFAME Loot Council

Fork de RCLootCouncil para la guild N O F A M E (WoW Forever). Los raiders solo dicen si quieren un objeto, y el addon calcula a quién le conviene más. El council ve por qué, y el lootmaster confirma la entrega.

## Qué cambia respecto al addon original

| Antes | Ahora |
|---|---|
| Need / Greed / Minor Upgrade / Pass | **Interested** / **Pass** |
| El council compara a mano | Nota de 0 a 100, estrella y fila resaltada para el recomendado |
| Sin datos de raid | Parse, asistencia, consumibles y objetos recientes de cada jugador |
| Aspecto clásico | Tema plano y oscuro "NOFAME" (se puede cambiar en las opciones) |
| 15 filas, con los que pasan incluidos | 20 filas, y los que pasan ocultos (se muestran con *Filter*) |

Los raiders pueden seguir usando el RCLootCouncil oficial: verán los mismos dos botones. El fork lo necesitan el lootmaster y el council.

## Cómo funciona

Un addon de WoW no puede conectarse a internet. Por eso hay dos piezas:

1. **La herramienta de sincronización** (`tools/wcl_sync`) consulta Warcraft Logs desde un ordenador y crea un texto.
2. **El addon** importa ese texto, lo reparte al council y calcula las notas.

```
Warcraft Logs  ->  wcl_sync  ->  portapapeles  ->  /rc guild (Import)  ->  council  ->  votación
```

La guild no tiene logs asignados en Warcraft Logs, porque se suben como logs personales. La herramienta los encuentra a través de los miembros: cuenta como raid de la guild todo pull en el que al menos la mitad de los jugadores son de la guild.

## Instalación en Windows

Sigue la [instalación del README](../README.md#1-instala-el-addon). El ZIP separa la carpeta que va en WoW de la herramienta de Warcraft Logs.

La primera vez que se carga, el addon cambia **una sola vez** los botones, los filtros y el panel de detalles de cada perfil. Si tenías botones propios, se reemplazan. Después puedes cambiar lo que quieras en las opciones.

## Sincronizar con Warcraft Logs

### Preparación (una vez)

1. Instala Python 3.8 o posterior desde [python.org](https://www.python.org/downloads/). En Windows, marca *Add python.exe to PATH*.
2. Crea un cliente en <https://www.warcraftlogs.com/api/clients/>.
3. Crea un fichero llamado `.env` en la raíz del repositorio, o junto a `wcl_sync.py`:

   ```
   WCL_CLIENT_ID=tu-id
   WCL_CLIENT_SECRET=tu-secret
   ```

**No compartas las credenciales.** Git ignora `.env`, la caché de informes y el fichero de importación. Si repartes el addon, excluye también la carpeta `tools` entera.

### Cada semana, antes de raidear

1. En Windows, haz doble clic en `tools\wcl_sync\sync.bat`. En Mac, ejecuta `python3 tools/wcl_sync/wcl_sync.py --wait`.
2. Espera a que diga *Copied to the clipboard*. El texto también queda en `tools/wcl_sync/guild_data.txt`.
3. En el juego, escribe `/rc guild`, pulsa **Import**, pega con Ctrl+V y pulsa **Accept**.

Una sincronización puede necesitar varias horas. Warcraft Logs tiene [cuotas de aplicación y de base de datos](https://www.warcraftlogs.com/v2-api-docs/warcraft/ratelimitdata.doc.html). Si se agota alguna, `sync.bat` muestra la hora local del siguiente intento y continúa automáticamente. Deja la ventana abierta.

Si cierras la ventana, vuelve a abrirla en las seis horas siguientes al inicio. El programa reutiliza las consultas completadas de esa sincronización. Conserva los informes terminados para futuras ejecuciones y solo sustituye `guild_data.txt` cuando ha terminado de consultar todos los personajes. Si no encuentra pulls de la hermandad, mantiene el fichero anterior.

Para guardar solo el fichero sin cambiar el portapapeles, ejecuta `py -3 tools\wcl_sync\wcl_sync.py --wait --no-clipboard` desde la raíz del repositorio. Sin `--wait`, el programa indica cuándo puedes reanudarlo y sale.

La exportación incluye a los personajes que hayan participado en al menos un pull de la hermandad. Se consulta DPS para los DPS y HPS para los sanadores. Los tanques se omiten en la consulta de parses. Si Warcraft Logs no devuelve ninguna mediana, el campo queda vacío y el addon le da el valor neutral.

### Repartir los datos al council

Se envían solos al council cuando el lootmaster empieza una sesión de botín. También puedes hacerlo a mano con **Share** en `/rc guild`. Solo lo reciben los miembros del council que estén en la raid y tengan el fork; los raiders no reciben nada.

El council se elige como siempre, en `/rc council`.

## Cómo se calcula la recomendación

El orden es este:

1. **Raider antes que trial, siempre.** Cuenta como raider todo rango igual o superior a `Raider`. Trial, sociales y gente de fuera de la guild van detrás, aunque tengan mejor nota.
2. **Nota más alta.** Si hay empate, se muestran todos y decide el council.

| Criterio | Peso | De dónde sale |
|---|---|---|
| Objeto | 30 | BiS de su especialización = máximo. Si no, según la diferencia de ilvl, hasta un 70 %. Ya equipado = 0 |
| Asistencia | 20 | Raids semanales a las que fue desde su primera raid con la guild (últimas 8 semanas) |
| Objetos recientes | 20 | Objetos ganados en los últimos 14 días: ninguno = 100 %, uno = 50 %, dos = 33 % |
| Parses | 15 | Media de los parses medianos. No se aplica a tanques. Healers por HPS |
| Consumibles | 10 | Por pull: flask o 2 elixires, comida, y aceite o piedra en el arma. Cada parte vale un tercio |
| Tiempo en la guild | 5 | Desde su primera raid con la guild en Warcraft Logs, comparado con el más antiguo |

- **Dato desconocido:** cuenta como la mitad, ni premia ni castiga. Con menos de la mitad de los datos, la nota lleva un `?`.
- **Asistencia:** cuenta una vez por raid y semana. Dos grupos de Barrow Deeps en la misma semana son una sola raid. Faltar a una raid de la semana en curso todavía no penaliza.

Los pesos, el rango de raider y los días se cambian en `/rc config` > *Master Looter* > *Recommendations*.

## Usarlo en raid

1. El lootmaster inicia la sesión como siempre.
2. Los raiders pulsan **Interested** o **Pass**.
3. El council ve la ventana de votación ordenada por nota. Al pasar el ratón por un jugador se abre el desglose.
4. El lootmaster pulsa **Award** bajo *Recommended* y confirma. También puede dárselo a otro con clic derecho, como antes.

Columnas nuevas: **Score** (nota), **BiS**, **Parse**, **Att.** (asistencia), **Cons.** (consumibles) e **Items** (objetos recientes).

## Cómo probarlo

### 1. Tests automáticos

No necesitan WoW:

```bash
python3 tools/wcl_sync/test_guild_data.py
python3 tools/wcl_sync/test_wcl_sync.py
python3 tools/bis/test_extract_bis.py
```

Los del addon necesitan Lua 5.1 o LuaJIT, con `busted` y `rxlua` instalados con LuaRocks:

```bash
busted -f .busted --lpath="__tests/?.lua;__tests/wow_api/?.lua" --no-coverage
```

### 2. Tú solo, en el juego

Activa antes los errores con `/console scriptErrors 1`.

- [ ] `/rc version` abre sin errores.
- [ ] `/rc guild` abre la ventana *Guild Data* y dice que no hay datos.
- [ ] Importar un texto cualquiera da error y no cambia nada.
- [ ] Importar el texto de la herramienta dice cuántos jugadores hay.
- [ ] Tras `/reload`, `/rc guild` conserva los datos.
- [ ] `/rc test 3` y empezar la sesión: la ventana de botín solo tiene **Interested** y **Pass**.
- [ ] Al pulsar **Interested**, apareces en la votación con nota y estrella.
- [ ] Al pasar el ratón por tu fila se ve el desglose de la nota.
- [ ] `/rc config` > *Master Looter* > *Recommendations*: cambiar un peso cambia la nota.

### 3. Con varios candidatos simulados

Fuera de grupo y de combate, usa `/rc demo` y pulsa **Iniciar**. La prueba abre la votación de *Halberd of Regret* con tu personaje y cuatro candidatos ficticios. El BiS de Demo Oak y las puntuaciones de los interesados aparecen de inmediato. Con los pesos de fábrica, Demo Ember tiene más puntos pero su rango de Trial le deja detrás de los Raiders. Usa **Filter** para mostrar a Demo Mist, que ha pasado, y **Abort** para salir. La prueba lleva su etiqueta en la ventana y la entrega de objetos está desactivada.

La ventana **N O F A M E Loot Council** muestra sus datos en inglés en el cliente inglés. En pantalla, el historial también muestra en inglés los nombres de objetos que conoce el cliente y las respuestas estándar de un cliente español. Los textos guardados conservan su valor original.

### 4. En grupo, antes de una raid real

Con dos o tres personas, y al menos un oficial en el council con el fork:

- [ ] Uno con el RCLootCouncil **oficial** ve **Interested** y **Pass**.
- [ ] El oficial del council ve las columnas con datos sin haber importado nada.
- [ ] Un raider que no es del council no ve la votación ni los datos.
- [ ] Con un `Trial` y un `Raider` interesados, se recomienda al raider.
- [ ] **Award** abre la confirmación con el jugador correcto, y el objeto se entrega.
- [ ] Al repetir `/rc test`, quien ganó un objeto de verdad tiene uno más en *Items*. Los de prueba no cuentan.

### 5. Primera raid real

Durante la primera noche, comparad la recomendación con lo que habría decidido el council. Si no coincide a menudo, ajustad los pesos.

## Problemas frecuentes

| Problema | Solución |
|---|---|
| *Warcraft Logs rejected the credentials* | Revisa el `.env`. El ID es largo y con guiones |
| *Reached the Warcraft Logs limit* | Reanuda a la hora indicada o abre `sync.bat` para que espere automáticamente |
| *The text is incomplete* | Copia otra vez todo el contenido de `guild_data.txt` |
| *You already have newer data* | Alguien ya compartió datos más recientes. No hay que hacer nada |
| Un jugador sale con `-` | No tiene raids registradas con la guild, o su nombre cambió |
| Nadie sale como BiS | El juego debe estar en inglés: la lista BiS usa nombres en inglés |
| Todos salen como trial | El rango no se llama `Raider`. Cámbialo en *Recommendations* |
| Avisos de versión antigua | Hay una versión oficial más nueva. Ver *Traer cambios del addon original* |

## Limitaciones

- **Offspec:** con un solo botón no se distingue main de offspec. Un raider que quiera algo para offspec irá por delante de un trial que lo necesite.
- **Raids sin log** no cuentan para asistencia, consumibles ni antigüedad.
- **La antigüedad es aproximada:** es la fecha de la primera raid registrada, no la de entrada en la guild.
- **Alts:** cada personaje cuenta por separado.
- **BiS:** solo Tier 1, y solo la primera opción de cada ranura.

## Para quien toque el código

| Fichero | Qué hace |
|---|---|
| `Classes/Services/CandidateScore.lua` | Fórmula de la nota y el orden |
| `Classes/Services/Recommendation.lua` | Reúne los datos de cada candidato |
| `Classes/Services/GuildProfile.lua` | Botones y ajustes iniciales |
| `Classes/Data/GuildData.lua` | Importar, guardar y compartir |
| `Modules/VotingFrame/Insights.lua` | Columnas, estrella, desglose y botón **Award** |
| `Modules/GuildSync.lua` | Ventana de `/rc guild` |
| `Modules/GuildOptions.lua` | Opciones de *Recommendations* |
| `Utils/BisData.lua` | Lista BiS. Generada, no editar a mano |
| `tools/wcl_sync` | Sincronización con Warcraft Logs |
| `tools/bis` | Crea `BisData.lua` desde el PDF |

**Actualizar la lista BiS** con un PDF del mismo formato (necesita `pdftotext`):

```bash
python3 tools/bis/extract_bis.py ruta/al/nuevo.pdf
```

**Traer cambios del addon original:**

```bash
git remote add upstream https://github.com/evil-morfar/RCLootCouncil2.git   # solo la primera vez
git fetch upstream
git merge upstream/develop
```

Puede haber conflictos en `VotingFrame.lua`, `lootFrame.lua`, `Defaults.lua`, `Button.lua`, `Frame.lua` y el `.toc`. Pasa los tests después.

**Otra guild:** cambia `GUILD_ID` en `tools/wcl_sync/wcl_sync.py`.
