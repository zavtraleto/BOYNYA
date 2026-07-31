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
- Bounded creature test room (`levels/test_room.tscn`) — walls, columns, a divider for
  occlusion, lamps + creatures; `main.tscn` = Player + room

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
anything? — tuned in `test_room.tscn` (lamp/creature counts + `d/r/R`).

## Implemented, awaiting in-editor confirmation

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

  `levels/test_room.tscn` переименован в `levels/level_test.tscn` (переименование — Максима) и
  переделан в **смотровую**: пустая комната `40 × 40` м, потолок на `6.0`, из содержимого только
  шесть светильников — **по два каждого нового типа**, парами на `x = ±9`, рядами по `z = −13 / 0 / +13`
  (малые квадраты, трубки, большие квадраты). Ни существ, ни колонн: сравнивать формы можно только
  бок о бок и без того, чтобы кто-то их выпивал — все шесть стоят на полном заряде постоянно.
  Вход — люк прибытия в углу `(−16, −16)`, выход — люк в полу в противоположном `(16, 16)`, так что
  путь через комнату проходит мимо всех трёх типов. `next_floor` у выхода не задан: `main.gd`
  перезапускает этот же этаж, что для смотровой и нужно.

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
    В старой узкой комнате она торчала сквозь стены; в смотровой `40 × 40` края объёмов доходят до
    `x = 15` при внутренней грани стены на `19`, то есть запас `4` м и наружу ничего не лезет.
    **Но это свойство комнаты, а не решения** — в тесном коридоре объём вылезет снова, и первым
    крутить тогда `area_range`, а не плотность.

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

- Люк как настоящая дыра: падение, ветер, огонёк (2026-07-30) — выход перестал быть зелёным
  ящиком у стены. Две новые сцены, обе — `CSGCylinder3D` с операцией **вычитания**, которые
  кладутся ребёнком плиты пола/потолка и режут в ней настоящее отверстие: `world/hatch.tscn`
  (выход: триггер + огонёк + шахта + ветер, `world/hatch.gd` + `world/hatch_audio.gd`) и
  `world/arrival_hatch.tscn` (прибытие: дыра в потолке, **она же точка входа** — входит в группу
  `"spawn_point"` и несёт запас кармана, `world/arrival_hatch.gd`). Дыра настоящая и для физики:
  коллизия у CSG строится корневой фигурой из итогового браша, так что вычитание протыкает и меш,
  и коллайдер. `scenes/main.gd` не изменился по поведению — контракт `floor_finished(next_floor)` и
  группы `"exits"` / `"spawn_point"` те же; добавлен только `push_warning`, когда на этаже больше
  одной точки входа.

  Падение — одно непрерывное событие поперёк смены этажа. `player.gd` получил не состояние, а шов:
  сигналы `fall_began` / `fall_ended`, `begin_fall()` (зовёт люк, утиной типизацией), гашение
  бокового ввода в шахте (`fall_drag`) и — главное — `enter_floor()` больше не обнуляет
  вертикальную скорость, пока игрок падает (`arrival_speed_max`). Ветер падения живёт на игроке
  (`entities/player/fall_audio.gd`, **не 3D**-плеер: он в ушах, а не в комнате), поэтому проходит
  сквозь склейку, на которой этаж перестаёт существовать. Огонёк у края — обычный `OmniLight3D`
  **без скрипта**: в `"lights"` не входит, существа его не видят по построению, `creature.gd` и
  `lamp.gd` в этом проходе не открывались. Новая шина `World` в `default_bus_layout.tres`.

  Проверено прогоном живой игры через сервер взаимодействия (headless, на первой версии чисел):
  луч вниз по центру люка не находит пола, в трёх метрах в стороне находит; огонёк ни в `"lights"`,
  ни в `"lamps"`; два порыва ветра подряд разошлись по высоте, громкости, длине и паузе; падение —
  `_falling` включается через `0.55` с после шага за край, смена этажа **со звуком, который не
  прервался**, выход из потолка со скоростью `-6` м/с (кэп сработал), приземление, карман `3/3`,
  руки пусты; луч вверх сквозь люк прибытия проходит, в четырёх метрах в стороне упирается в потолок;
  вброшенная в шахте боковая скорость `6.93` м/с гаснет в ноль за четверть секунды.

  **Правки после первого показа (тот же день):** взгляд (рыскание и тангаж) больше не сбрасывается,
  пока игрок падает — точка входа задаёт направление только тем, кто приходит, а не падает; ради
  этого `enter_floor()` получил аргумент `yaw`, и оболочка рыскание больше не пишет, а передаёт.
  Падение удлинено до `2.0–3.2` с, потому что темнота в шахте прячет склейку целиком; ограничение
  «всё падение обязано влезть в `3.9` с записи» снято переимпортом `fall_down_wind.wav` в
  пинг-понг-петлю. Шахта над потолочным люком получила настоящие стенки и крышку
  (`create_trimesh_collision()` + `backface_collision = true`), иначе брошенный вверх гриб улетал
  сквозь неё из уровня; у выходного люка шахта остаётся декорацией сознательно — гриб, уроненный в
  дыру, потерян, и это честная цена. **Ощущение по-прежнему не проверено — это пас Максима.**
  → в Confirmed после просмотра в редакторе.

- Система этажей: точка входа + переход (2026-07-30) — игрок больше не живёт в сцене этажа.
  `scenes/main.tscn` стал вечной оболочкой (`Player` + `RetroPost` + пустой `Floors`) со
  скриптом `scenes/main.gd`, который один во всём проекте трогает дерево: выдирает старый
  этаж, строит новый, ставит игрока. Новый `world/spawn_point.gd` (`Marker3D`, группа
  `"spawn_point"`) — точка входа этажа: позиция, поворот по рысканью и запас кармана на этаж.
  `world/finish_zone.gd` перестал сам перезагружать сцену: у него `@export var next_floor`
  и сигнал `floor_finished(next_floor)`, группа `"exits"`, защёлка `_used` от повторного
  срабатывания. У игрока появился `enter_floor()` — всё, что раньше давала пересборка узла
  (сброс `_dead`, скорости, состояния, тангажа камеры, рук и счётчиков), теперь делается явно,
  потому что игрока никто больше не пересоздаёт. Порядок забега: `main.gd` знает только
  первый этаж, дальше ведут указатели на выходах. `level_1` → `test_room`; у `test_room`
  указатель пуст, значит он перезапускает сам себя.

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
  остаются чёткими и неквантованными. В `test_room.tscn` убран AgX-тонемап (`tonemap_mode`
  теперь `0`, Linear) — плёночная кривая гасит насыщенность и съедает «области цвета» до того,
  как квантователь их увидит.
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
- ~~A hatch as an actual hole in the floor~~ — done 2026-07-30, see §Implemented above; the green
  box is gone from both levels. Still open in the same area: `world/finish_zone.gd` is now dead
  code and is held for deletion until the hatches are confirmed in the editor
