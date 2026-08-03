# Build state

Updated by Claude Code when a slice is confirmed working in the editor.
Only list what has been run and seen. Prompted ≠ built. Built ≠ confirmed.

## Confirmed in engine

- Graybox megastructure hall — columns, `WorldEnvironment` fog, retro low-res render
- `CharacterBody3D` + camera, walking. **Note:** jump + ledge-mantle are still live in
  `player.gd` / `player.tscn` (`State` enum `HANGING`/`MANTLING`, `LedgeDetector`,
  step-up assist). `DECISIONS.md` §Движение and the CLAUDE.md closed-verb-set both mark
  the extra movement verbs for removal after the loop — that removal is not done yet.
- Dark scene — ambient at zero, point light with shadows
- Throw (two-stage) — take a mushroom out of the pocket into the hand (keys 1/2), then
  throw; a Svetovik leaves the hand and lands
- Light economy, lamp side — `lamp.gd` is a well: `energy` drains when a drinker reports
  its draw and regenerates at `r`; hysteresis relight (dark at `energy 0`, relights only
  past `relight_fraction`); `energy` drives intensity **and** range together. Works on
  `OmniLight3D` and `SpotLight3D`. Live/dead split across two groups (`"lamps"` all,
  `"lights"` lit-only)
- Visible light source — each lamp carries an emissive orb the lamp dims/hides in lockstep
  with `energy`; per-instance material so lamps dim independently
- Svetovik = battery — `regen_rate 0`, drains only when drunk (no self-discharge), dims
  out and frees itself at `energy 0`; the old lifetime timer is gone
- Pocket inventory (confirmed 2026-07-28) — per-floor stock `svetovik_pocket` /
  `svetoed_pocket` set on the floor scene; hands start EMPTY; take out with 1/2 into the
  right/left hand, then throw from the hand; bottom-left HUD counter (`hud.gd`); debug
  key M toggles infinite auto-supply (pocket never drains). This **is** the per-floor
  Svetovik limit (finite starting stock); how it replenishes mid-floor is still open.
- Svetoed — throw path wired (left hand, right-click): take out with 2, lock onto the lit
  lamp under the crosshair within `svetoed_aim_cone` and home to it, else fall inert on a
  whiff (`svetoed.gd`, `player._throw_svetoed` / `_aimed_lit_light`). Take-out + throw ran
  in the 07-28 pocket pass; the homing-and-draining-a-lamp behaviour is not separately
  logged as confirmed yet.
- Debug scaffolding (prototype-only, retire with creatures) — K drains / L refills the
  lamp under the crosshair (angular pick, no collider needed)
- Creature brain (confirmed 2026-07-27; **sight rewritten 2026-07-30, not yet re-confirmed
  in the editor**) — three states (seeking / drinking / wall-following), a function of light
  only, never references the player. Perception is three separate questions: a 3D distance
  gate (`sense_radius` + the lamp's `current_reach()`, two spheres), then "can I see light
  from it", then "can I reach it to drink". Seeing light means either the bulb is in view
  (direct ray + two `peek_offset` rays that clear a column near the lamp) **or** a surface
  the lamp genuinely lights is in view — found by fanning `spill_rays` bearings over a
  sphere from the creature and testing each landing point. Every candidate point must pass
  `_is_lit()`: inside the lamp's reach **and** a clear ray *from the lamp*. That second ray
  is the whole fix — the old code accepted any point inside the glow sphere, so a ceiling
  slab standing inside that sphere was discarded and creatures drank lamps through the
  floor above. Drinking needs more than sight: `_lamp_reachable()` demands a clear line to
  the lamp body, with `mount_slack` so a lamp sitting on a wall face stays drinkable.
  Re-scans on a jittered `randf_range(0.2, 0.5)s`; the fan is memoised per scan, so a
  creature with a lamp in plain sight casts 3 rays, not 27. Drinks via
  `lamp.drink(d)` (draws stack, `d > r` so lamps die, dead ones leave `"lights"` and it
  re-routes). Wall-follows by forward-until-geometry + right-hand rule when nothing is
  visible, slower in the dark via `move_speed_in_darkness` (now wired in WANDERING).
  Collision layers split `world` / `creatures` / `player` so sight rays hit only geometry
  (never the player — no reference needed)
- Bounded creature test room — walls, columns, a divider for occlusion, lamps + creatures. Lived at
  `levels/test_room.tscn` → `levels/level_test.tscn`; **both are gone** (2026-08-02). What it was for
  is now `dev/dev_floor.tscn`, see §Implemented below.

## Next slice — the game loop

The economy runs on its own. Remaining player-facing pieces before the floor is a *game*:

1. ✅ `energy` on a light source: drains per drinker at `d`, regenerates at `r`, `d > r`
2. ✅ `energy` drives range and intensity (plus visible source; Svetovik = battery)
3. ✅ Creature: seeking / drinking / wall-following, switching on `energy == 0` and on
   line-of-sight visibility within `R`
4. ✅ (code) Sound marker on the starving state (sated = silent, hungry = noisy) — built as a
   parametric audio layer, see §Implemented, awaiting in-editor confirmation. Feel not judged yet.
5. Contact → death → floor restart — **implemented, awaiting in-editor confirmation.**
   Player-side `KillZone` `Area3D` (mask = creatures) emits `died` on contact; the run shell
   rebuilds the floor the player died on. Rebuilding the floor's `PackedScene` resets every
   creature to its spawn, lamp energy, the pocket stock and both hands in one go — no
   per-node reset code. **Superseded mechanism:** this used to be
   `get_tree().reload_current_scene()` called from both the player and the exit, which only
   meant "this floor again" while `main.tscn` contained exactly one hardcoded floor. See
   §Floor system below. → move to ✅ once verified in the editor.

**Question it answers:** is it interesting to just watch the floor live, before throwing
anything? — tuned in `dev/dev_floor.tscn` (lamp/creature counts + `d/r/R`).

## Implemented, awaiting in-editor confirmation

- Скотопическая темнота + адаптация глаза (2026-08-02) — **ничего из этого ещё не было на экране,
  и это самое видимое изменение картинки за всё время проекта.** Проверено только парсингом и
  загрузкой сцен.

  Тёмные области экрана перестают быть `#000000` и разрешаются в **эйгенграу** — тусклое серо-синее
  поле, — а вокруг игрока на 3–5 метров проступает **ближнее поле**. Сигнал для него даёт настоящий
  инертный источник на игроке (`Player/Camera3D/NearField`), а не шейдер: поверхность, получающая
  ноль, возвращает ноль при любом усилении. Это и есть граница с отвергнутым «Послесвечением»
  (`DECISIONS.md`).

  **Первая версия этого была неверной и переделана 2026-08-03.** Сигнал брался из подъёма
  `ambient_light_energy` до `0.02`, а постоянный ambient в Godot **плоский** — ни нормали, ни
  расстояния, ни перекрытия (`scene_forward_clustered.glsl:1742` и `:2185`, замер записан в
  `DECISIONS.md`). На грейбоксе он красил весь этаж одним значением, усиление разгоняло это до
  потолка по всему экрану, и вместо читаемости выходила яркая шумная пелена без цвета. `ambient`
  возвращён в `0.0` в обеих сценах. Заодно зерно перестало быть ковром по всему кадру: его
  амплитуда теперь идёт как `sqrt(сигнала)` (дробовой шум), поэтому пустая темнота ровная, а зерно
  живёт на ближнем поле.

  **Адаптация асимметрична, и в этом весь геймплей:** рушится за доли секунды под светом,
  отстраивается секундами в темноте. Отдельной «кнопки ослепления» нет и заводить её нельзя — выход
  из светового пятна **уже** производит этот такт. У света появилась вторая, **отложенная** цена
  (`DESIGN.md` §Несущие конструкции): вынутый Световик выжигает ночное зрение, и счёт приходит
  после того, как ты его бросил.

  Где что лежит. Шейдер — восемь uniform'ов в **уже существующем** `rendering/retro_post.gdshader`,
  до квантователя (второй проход отвергнут, `DECISIONS.md` §Код: слой `100` накрыл бы HUD, второе
  копирование бэкбуфера, и зерно после квантователя минует палитру). Глаз — новый
  `entities/player/vision.gd`, `Node` под `Player/Camera3D`: считает свет, реально падающий на
  камеру, по группе `"lights"` через `lamp.lights_point()` / `emitter_point_toward()` /
  `current_throw()` плюс собственный луч перекрытия по `WORLD_MASK`. `creature.gd` **не тронут** —
  ни строки; ссылок на игрока по-прежнему ноль. Связывает их оболочка одной строкой
  (`scenes/main.gd`, и та же строка в `dev/dev_floor.gd`) — `retro_post.gd` получает голый float и
  по-прежнему не знает про лампы, существ и игрока.

  **`RetroPost` включён в обеих сценах** (`visible false → true`): он стоял выключенным, то есть
  ретро-картинки на экране тоже не было. `level_1` приведён к правилу `tonemap_mode = 0` — плёночная
  кривая AgX давит околочёрное, то есть съедала бы ближнее поле до того, как шейдер его увидит.

  **Что проверять в редакторе.** Сначала в `dev/dev_floor.tscn` (F6) поставить `pixel_size = 1` и
  `levels = 32` — так квантователь становится почти прозрачным и судится **одна** новая вещь, а не
  две сразу; потом вернуть `4` / `5`.
  1. **Ближнее поле есть и оно размером с задачу.** Встать в тёмном месте: 3–5 м пола и ближней
	 стены читаются, дальше — ровное эйгенграу. Провал — либо не видно ничего (первым смотреть
	 `tonemap_mode`, потом `scotopic_gain`), либо видно пол-комнаты (ронять `omni_range` на
	 `NearField`).
  2. **Пустота ровная, а не в шуме.** Зерно должно жить только на ближнем поле. Если весь кадр в
	 шуме — огибающая `sqrt(rod_norm)` не работает; если ближнее поле слишком «грязное» — ронять
	 `noise_intensity`.
  3. **Не белое.** Ближнее поле должно быть заметно темнее освещённого лампой пола (`≈0.33`).
	 Слишком ярко или обесцвечено — первым `rod_ceiling`, вторым `scotopic_gain`, `light_energy` на
	 `NearField` трогать последним (см. почему в шапке `vision.gd`).
  4. **Ближнее поле упирается в стены.** Встать вплотную к стене: за ней темно. Если сквозь стену
	 виден соседний зал — у `NearField` выключились тени.
  5. Такт ослепления: постоять в пятне ~10 с и выйти. Комната проваливается почти в чёрное,
	 ближнее поле отстраивается за несколько секунд.
  6. Цена Световика: достать (1), дать разгореться, подержать, бросить. Несколько секунд слепоты
	 после броска — это и есть выигрыш дизайна.
  7. **Темнота не должна показывать путь.** Пройти незнакомый тёмный коридор. «Там что-то стоит» —
	 да; проложить маршрут — нет. Провал здесь отменяет подход, а не число: ронять `omni_range` и
	 `scotopic_gain`, а не `rod_ceiling` (он держит анти-гамму).
  8. Зерно не должно собираться в структуру при медленном повороте на месте.
  9. Анти-гамма: выкрутить яркость монитора. Пустота светлеет и **не** становится читаемее.

  **Чего headless-проверка здесь не доказывает, и это надо назвать:** под `--headless` нет
  рендер-устройства, поэтому **GDShader не компилируется вовсе**. Парсинг и загрузка сцен чистые, но
  синтаксис шейдера не проверен ничем — первая же ошибка в нём вылезет только при открытии
  редактора.

- Песочница и уборка мёртвых сцен (2026-08-02) — **ничего из этого ещё не было на экране.**
  Проверено только парсингом и загрузкой сцен (`main.tscn` и `dev/dev_floor.tscn` по отдельности).

  **`dev/dev_floor.tscn` + `dev/dev_floor.gd`** — комната для настройки, запускается `F6`. Комната
  `50 × 30` м с потолком на `8`, две колонны и перегородка на перекрытие обзора, **все четыре типа
  светильника в ряд** (круглый `lamp.tscn` с `omni_range 9`, малый квадрат `0.6`, трубка `3.0 × 0.2`,
  большой квадрат `1.0`), три существа по дальним углам, свой `WorldEnvironment` и свой `RetroPost`.
  Числа комнаты посчитаны, а не подобраны — см. `TUNING.md`.

  Сцена **несёт своего игрока** и не является этажом: у неё нет ни `SpawnPoint`, ни `Exit`, и
  `scenes/main.gd` её не грузит. Ровно так были устроены `dev/dev_world.tscn` и старый
  `dev/dev_floor.tscn` — и ровно поэтому обе молча сломались: игрок в сцене есть, а `enter_floor()`
  ему никто не звал, поэтому `_floor_root` оставался `null` и **первый же бросок падал**. Здесь
  корневой скрипт зовёт `player.enter_floor(self, …)` — тот же метод, что зовёт оболочка, а не своя
  копия сброса. Рестарт — `reload_current_scene()`, мгновенно, по смерти и по `F4`.

  **Карточка между этажами снята целиком** (`DECISIONS.md`): нет `scenes/transition_card.gd`, узла
  `Card`, паузы дерева, `@export var card` на выходе и второго параметра `floor_finished`. Смена
  этажа и смерть теперь жёсткий срез без экрана. Держится это на том, что срез приходится на дно
  пустоты, где и так черно. **Это видимое изменение, которого раньше не было на экране** — судить
  надо именно момент выхода, а не то, что стало быстрее.

  **Удалено как мёртвое** (проверено grep'ом по всем `.tscn` / `.gd` / `.tres`): `dev/dev_world.*`,
  `dev/blocks.tscn`, `dev/blocks.meshlib`, `world/arrival_hatch.tscn` (ссылался на
  `world/arrival_hatch.gd`, которого нет), `world/wall_slab.*`, `levels/level_test.tscn`,
  `world/exit_audio.gd`. Записи `.wav` для ветра **оставлены** — узлов звука в `world/exit.tscn` нет
  ни одного, то есть выход нем и всегда был нем; это дырка, а не потеря (`TASKS.md`).

  **Что проверять в редакторе:** (1) бросок в песочнице не падает на `null` — это тот самый баг;
  (2) смерть о существо возвращает комнату мгновенно, без чёрного экрана; (3) `F4` — то же самое по
  требованию; (4) объёмы света не торчат сквозь торцевые стены (запас ровно `6` м); (5) в
  `main.tscn` — виден ли срез при выходе в проём. Провал (5) — это цена, названная в `DECISIONS.md`,
  и решать её дизайном, а не откатом.

- Формы света: светильник с площадью (2026-07-31) — **ничего из этого ещё не было на экране.**
  Проверено только парсингом, загрузкой сцен и замером в живой игре через `eval`; ни ощущение, ни
  вид не судились. Спека — `docs/superpowers/specs/2026-07-31-light-forms-design.md`.

  `world/lamp.gd` перестал спрашивать, каким типом света он надет: `omni_range` / `spot_range` /
  `area_range` — это один и тот же `PARAM_RANGE`, поэтому форк по классу узла удалён целиком.
  Появился **излучатель** — поверхность с площадью: `emitter_area()`, `emitter_half_extent()`,
  `emitter_point_toward(p)`, `current_throw()`, `lights_point(p)`, `bright_point()`. Колодец теперь
  выводится (`max_energy = energy_density × emitter_area()`), а `current_reach()` сменил смысл на
  **габаритный радиус** при том же имени — он остался тем, чем был для дешёвого гейта существа, и
  им одним. Новая сцена `world/lamp_area.tscn`: `AreaLight3D` с тем же `lamp.gd`, три типа = три
  значения `area_size`, не три ассета. Излучение **односторонее** (локальный −Z), то есть
  «свет не пересекает этажи» получил физическую опору, а не только проверку лучом.

  `entities/creatures/creature.gd`: `_is_lit` / `_light_visible` / `_ray_reaches_glow` принимают
  **узел** лампы и спрашивают у неё форму; луч перекрытия пускается от ближайшей точки на
  излучателе, а не из центра. `_arrived` / `_lamp_reachable` / `_seek_dir` меряют туда же — это и
  есть то, из-за чего вдоль трубки помещается несколько тел. Состояний по-прежнему три, ссылок на
  игрока по-прежнему ноль (проверено: `State.size() == 3`).

  Видимый объём света — аддитивный неосвещаемый меш (`volume_mesh`), масштабируемый в
  `current_throw()`, невидимый у мёртвой лампы. Объёмный туман отвергнут (`DECISIONS.md`).
  `world/lamp.tscn` получил сферический объём, `lamp_area.tscn` — коробчатый.

  Смотровая под это жила в `levels/level_test.tscn` — **удалена 2026-08-02** вместе со всеми
  ссылками на неё. Сравнивать формы теперь в `dev/dev_floor.tscn` (см. выше): там все четыре типа в
  ряд, но с существами и колоннами, то есть форма судится не в вакууме, а в работе.

  **Что проверять в редакторе** (спека, §Что проверяется в редакторе):
  1. Узнаётся ли форма излучателя по пятну при `pixel_size 4` / `levels 5`. Провал — квадрат и
	 трубка дают неразличимые пятна, и тогда вторая ручка сложности не читается вовсе.
  2. Три существа и одна трубка: встают ли они **вдоль** неё, а не в одну точку.
  3. Малый квадрат: замечает ли его существо за секунды (ради этого есть `bright_point()`), а не
	 за полминуты.
  4. Отличим ли на глаз брошенный Световик (шар) от лампы здания (прямоугольник) без подсказки
	 цветом.
  5. Не съел ли аддитивный объём темноту: комната обязана остаться ровно такой же тёмной.

  **Два неизвестных по рендеру, которых в этом проекте никто ещё не видел** — назвать их отдельно,
  потому что провал любого из них отменяет подход, а не число:
  - **Читается ли `AreaLight3D` вообще при 480×270.** Прямоугольный излучатель на четырёх реальных
	пикселях может не отличаться от точечного ничем.
  - **Мягкая тень у area-ламп включена всегда** (`renderer_scene_cull.cpp:1795`), отключить нечем.
	Что с ней делает упорядоченный дизеринг — неизвестно: полутень может рассыпаться в шум, по
	которому читается форма комнаты, а это то же нарушение, что разобрано в `DECISIONS.md` §Код
	про равномерное квантование.
  - Побочно найдено при сборке: аддитивный объём **ничем не перекрывается** (он геометрия, а не
	свет), поэтому при `area_range = 9` его коробка имеет полуширину `~5–6` м вокруг светильника.
	В старой узкой комнате она торчала сквозь стены. **Это свойство комнаты, а не решения** — в
	тесном коридоре объём вылезет снова, и первым крутить тогда `area_range`, а не плотность.
	В `dev/dev_floor.tscn` это ограничение и определило размер: крайние светильники стоят ровно в
	`6` м от торцов, ближе нельзя.

- **Починено попутно, вне плана: `glow_mesh` не резолвился ни на одной лампе проекта.** Godot 4
  превращает сохранённый `NodePath` в объектный `@export` только если заголовок узла в `.tscn`
  объявляет `node_paths=PackedStringArray("...")`. Ни одна сцена этого не делала, поэтому
  `_setup_glow()` всегда выходил на первой строке, и **эмиссия шара-эмиттера никогда не тускнела с
  зарядом и никогда не принимала холодный цвет уголька** — то есть `DESIGN.md` §Симуляция («сам
  источник света тускнеет вместе со светом») и «холодный = инертный» на шаре не работали с самого
  начала. Затронуты `world/lamp.tscn`, `entities/throwables/held_svetovik.tscn`. Заодно снят
  залётный `glow_mesh = NodePath("../Lamp3/Glow")` у `Lamp2` в `levels/level_1.tscn` — он указывал
  на орб **другой** лампы, так что заработавший резолв дал бы заряду `Lamp2` управлять свечением
  `Lamp3`. **Это видимое изменение картинки, которого раньше не было на экране** — смотреть вместе
  с формами света.

- ~~Люк как настоящая дыра: падение, ветер, огонёк (2026-07-30)~~ — **снято целиком, кода нет.**
  Люк был `CSGCylinder3D` с вычитанием под плитой пола, плюс парная дыра в потолке следующего
  этажа, плюс четыре механизма, тянувшие одно падение через смену этажа. Всё это заменено проёмом
  между сегментами стены и пустотой за ним (`world/exit.tscn`), а причины разобраны в
  `DECISIONS.md` §Люк и §Бесшовный переход. Удалены: `world/hatch.*`, `world/arrival_hatch.*`,
  `entities/player/fall_audio.gd`, `world/finish_zone.gd`. Из наблюдений того прохода уцелело одно,
  и оно всё ещё стоит того, чтобы его помнить: **скрытый CSG-узел исключается из кисти**, то есть
  «спрятать» вычитание значит заварить дыру, — а вот у **корневой** CSG-фигуры коллизия строится
  независимо от видимости (`csg_shape.cpp:906`), поэтому невидимый потолок в `level_1` всё ещё
  твёрдый.

- Система этажей: точка входа + переход (2026-07-30) — игрок больше не живёт в сцене этажа.
  `scenes/main.tscn` стал вечной оболочкой (`Player` + `RetroPost` + пустой `Floors`) со
  скриптом `scenes/main.gd`, который один во всём проекте трогает дерево: выдирает старый
  этаж, строит новый, ставит игрока. Новый `world/spawn_point.gd` (`Marker3D`, группа
  `"spawn_point"`) — точка входа этажа: позиция, поворот по рысканью и запас кармана на этаж.
  Выход (сейчас `world/exit.gd`; тогда — `finish_zone.gd`, удалён) перестал сам перезагружать
  сцену: у него `@export var next_floor` и сигнал `floor_finished(next_floor)`, группа `"exits"`,
  защёлка `_used` от повторного срабатывания. У игрока появился `enter_floor()` — всё, что раньше
  давала пересборка узла (сброс `_dead`, скорости, состояния, тангажа камеры, рук и счётчиков),
  теперь делается явно, потому что игрока никто больше не пересоздаёт. Порядок забега: `main.gd`
  знает только первый этаж, дальше ведут указатели на выходах. У `level_1` указатель сейчас пуст,
  то есть он перезапускает сам себя — второго этажа в проекте нет.

  **Два места, где важен порядок, и оба проверены по `.godot-source/`:** `remove_child` идёт
  строго **до** `queue_free` — `queue_free` откладывает удаление до конца кадра, а из групп
  узел выходит только при выходе из дерева (`scene/main/node.cpp` `_propagate_exit_tree`), так
  что иначе лампы обоих этажей на один кадр лежали бы в `"lights"` вместе, и существо нового
  этажа могло бы нацелиться на лампу старого — нарушение «свет не пересекает этажи» чистой
  таймингой, без единой строчки про свет. И наоборот, группы можно спрашивать сразу после
  `add_child`: он синхронно прогоняет `_enter_tree` и `_ready` всего поддерева
  (`scene/main/node.cpp:3399-3402`), ждать кадр не нужно. Там же починено: брошенные грибы
  парентились в `get_tree().current_scene`, что теперь оболочка, — Световик с первого этажа
  остался бы лежать и светить на втором.

  Проверено прогоном живой игры через сервер взаимодействия (headless): старт на `Level1`,
  игрок в точке входа лицом к выходу; брошенный Световик — ребёнок этажа, а не оболочки;
  выход срабатывает ровно один раз; после перехода `Floors` держит один узел, группа `"lamps"`
  идёт `3 → 2` (а не `3 → 5`), брошенного гриба на новом этаже нет; смерть на втором этаже
  пересобирает **второй** этаж (новый instance id), руки пусты, карман `3/3`; пустой указатель
  перезапускает тот же этаж, и после четырёх загрузок подряд группы не накапливаются.
  **Ощущение не проверено — это пас Максима.** → в Confirmed после просмотра в редакторе.

- PS1-картинка: крупные пиксели + квантование цвета + упорядоченный дизеринг (2026-07-30) — новая
  папка `rendering/`, один узел `retro_post.tscn` (CanvasLayer, `layer 0`) в `scenes/main.tscn`.
  Крупные пиксели даёт **движок**, а не шейдер: `Viewport.SCALING_3D_MODE_NEAREST` +
  `scaling_3d_scale = 1/pixel_size` — 3D действительно рендерится в 480×270 и растягивается
  nearest-соседом, значит свет, тени, туман и glow считаются в низком разрешении. Свойства
  вьюпортные, поэтому `project.godot` не тронут. Шейдер на `ColorRect` читает кадр через
  `hint_screen_texture` и квантует цвет с 4×4 Байером, по одному порогу на **отрисованный**
  пиксель. `layer 0` держит проход ниже HUD (`layer 1`), так что прицел и счётчик кармана
  остаются чёткими и неквантованными. В окружении комнаты убран AgX-тонемап (`tonemap_mode`
  теперь `0`, Linear) — плёночная кривая гасит насыщенность и съедает «области цвета» до того,
  как квантователь их увидит. Правило для новых сцен: **у этажа `tonemap_mode = 0`**; в
  `dev/dev_floor.tscn` так и есть. ~~в `level_1` — **нет** (`tonemap_mode = 4`, AgX), и это надо
  либо привести к правилу, либо признать сознательным различием~~ — **закрыто 2026-08-02**,
  `level_1` приведён к правилу вместе со скотопическим проходом (см. выше): плёночная кривая AgX
  давит околочёрное, то есть съедала бы ambient-подсветку раньше, чем шейдер её увидит.
  Проверено измерением в работающей игре: `scaling_3d_mode = 5`, `scale = 0.25`,
  `render_size = (480, 270)`, слои `0`/`1`, `tonemap = 0`. **Ощущение не проверено — это пас
  Максима.** → в Confirmed после просмотра в редакторе.

- Уголёк + инертный свет (2026-07-29) — a dead lamp keeps a faint **cold, shadowless** pool
  instead of going fully black (`ember_fraction` now drives cast light too, plus new
  `ember_range` / `ember_color` in `world/lamp.gd`); colour and shadows swap on the lit/dead
  edge in `_switch_look()`. A spent Svetovik explicitly gets `ember_fraction = 0.0`. Creature
  code **unchanged** — dead lamps already leave `"lights"`, and an inert decorative light is a
  plain scriptless `Light3D` that never joins it. Parses and loads headless; feel not verified.
  Design rule it must obey: *marks a node, never reveals a path* (`DESIGN.md` §Симуляция).
  → move to Confirmed and log a `TUNING.md` line once seen in the editor.

- Разгорание Световика в руке (2026-07-29) — доставание перестало быть бесплатным. A Svetovik
  taken out of the pocket is a DEAD lamp for `randf_range(wake_min, wake_max)` seconds — cold,
  shadowless, outside `"lights"`, so creatures cannot perceive it at all; ~2 m of floor, ember
  doctrine. In the last randomised beat the cold glow stutters (the only warning), then it
  ignites at full charge, warm green, back in `"lights"`, pulling like a thrown Svetovik. New
  `entities/throwables/held_svetovik.{gd,tscn}` owns the fuse; new `starts_dark` export in
  `world/lamp.gd`; `svetovik.gd` now builds its lamp in `_ready()` so a thrown one is **alight in
  flight** (changed behaviour — previously dark until it landed). `creature.gd` **unchanged**.
  Also fixed in the same pass: both angle-based aim scans in `player.gd` now skip lights carried
  by the player, or a Svetoed right-click would have locked onto the player's own hand. Parses
  and loads headless; feel not verified. → move to Confirmed and log a `TUNING.md` line once seen
  in the editor.

- Параметрический звук (2026-07-29) — two continuous sources driven by simulation state, plus
  one-shots, on three mixer buses (`default_bus_layout.tres`: `Lamps` / `Creatures` / `Mushrooms`).

  **Lamps** — `world/lamp_audio.gd` on an `Audio` child of every lamp (so static lamps, thrown
  Svetoviks *and* the Svetovik waking in the hand all get it). Hum pitch/volume are a function of
  `energy` through Inspector-editable `Curve` shapes plus separate min/max ranges; a dying lamp also
  grows unsteady (two per-lamp randomised LFOs, `0.7–2.3` Hz + `3.1–5.7` Hz, volume dips only, never
  rises). Ignition and death are one-shots on the existing `light_relit` / `light_died` edges, on
  their own players so neither can cut the other; the hum fades in/out instead of clicking. `lamp.gd`
  gained exactly one line: `is_lit()`. Разгорание in the hand now has the wake-up sound that
  `held_svetovik.gd` reserved a seam for.

  **Creatures** — `entities/creatures/creature_audio.gd` on an `Audio` child. One voice, pitch and
  volume a function of hunger, continuous, never a switch between clips. Hunger is a 0..1 envelope
  owned by the audio component, NOT a value on the creature (see `DECISIONS.md`): `creature.gd`
  gained only `is_drinking()` and a `light_sighted` signal, and still has exactly three states and no
  awareness of the player. Nothing in the audio layer reads the player — distance is 3D attenuation
  only, verified by moving the player 500 m mid-drink and seeing pitch and volume not move at all.

  **Mushrooms** — `entities/throwables/mushroom_audio.gd`, fired by a new `struck_surface` signal on
  `thrown_body.gd` at the FIRST contact (not `came_to_rest`, which can be seconds later).

  **Debug** — F3 toggles a top-right readout of the nearest lamp's charge, curve output, base-vs-final
  pitch and dB, wobble, gate and bus, so a curve problem, an instability problem and a routing
  problem are told apart by eye. Raw-keycode binding, since `project.godot` is not edited.

  Verified by driving the running game over the interaction server: curve non-linearity (`1:9` ratio
  between the top half and the bottom quarter), instability zero at full charge and monotone
  downward, one-shots firing exactly once per edge, the fade never stepping (`0.014` max per frame),
  impact preceding rest by `267` ms, turn-cooldown suppressing retriggers without extending itself.
  **Feel is not verified — that is Maksim's pass.** → move to Confirmed and revisit `TUNING.md` after.

## Not started

- Svetoed homing/drain confirmation in-editor (throw path wired; behaviour not yet logged)
- `pick`-replenishment of the pocket / gribs placed on the floor — how the finite starting
  stock refills mid-floor (`DESIGN.md` §Открытые вопросы)
- Run-wide transferable pocket — Maksim wants the stock to travel between floors rather than
  be granted per floor. Deliberately deferred: it contradicts `CLAUDE.md` ("finite per-floor
  stock", "a per-floor limit is a primary difficulty knob") and `DESIGN.md` §Открытые вопросы
  ("задаётся на сцене этажа"), so it needs its own pass that edits those lines. Note the ban
  on an *unlimited* supply survives either way — what changes is the limit's scope, and the
  per-floor knob would become what a floor offers to pick versus what crossing it costs
- ~~A hatch as an actual hole in the floor~~ — abandoned, not done: the exit is a doorway onto a
  void instead (`world/exit.tscn`), and `finish_zone.gd` / `hatch.*` / `arrival_hatch.*` are all
  deleted. See §Implemented above and `DECISIONS.md`.
- **The exit makes no sound.** `world/exit.tscn` has no audio node at all, so the doorway cannot be
  found in the dark by ear — which is what `DESIGN.md` says it is for. The recordings exist
  (`assets/sound/exit_wind.wav`, `fall_down_wind.wav`) and the beacon was once written
  (`world/exit_audio.gd`, deleted 2026-08-02 as it was wired to nothing). This is the largest known
  gap between `DESIGN.md` and the build.
- **`level_1` is the only floor.** Its Exit's `next_floor` is unset, so it restarts itself. There is
  no second floor to cross into, which means the floor-to-floor path in `main.gd` is exercised only
  as a self-restart.
