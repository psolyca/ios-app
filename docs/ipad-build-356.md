# Build 356 — native iPad cards

Built on Build 355, without changing its notification protocol, bundle identifier, signing or authentication. These custom card names are native to this app, not web components. Home Assistant's raw dashboard editor can save them; its web frontend may show an unknown custom card. The following examples are individual cards — insert into a view's cards list, not in place of the entire dashboard.

## Expenses (no template sensors required)

```yaml
type: custom:ipad-expenses
title: Расходы
headers: [Сегодня, За месяц]
total_label: Итого
electricity_tariff: 9.32
gas_tariff: 9.39
today:
  electricity: sensor.kukhnia_gaz_meter_elektroenergiia_den
  gas: sensor.gaz_za_segodnia
month:
  electricity: sensor.kukhnia_gaz_meter_elektroenergiia_mesiats
  gas: sensor.gaz_za_mesiats
appearance:
  decimals: 0
  show_resource_names: false
  horizontal_dividers: true
  vertical_dividers: true
  icon_size: 36
  value_font_size: 30
  unit_font_size: 15
  electricity_icon: mdi:flash
  electricity_icon_color: "#FBBF24"
  gas_icon: mdi:fire
  gas_icon_color: "#FB923C"
  value_color: "#FFFFFF"
  cost_color: "#86EFAC"
grid_options:
  columns: 24
  rows: auto
```

Wh sensors are converted to kWh before calculation; costs and totals use unrounded values, then the display is rounded. If a number is missing or the energy unit is incompatible, it shows —. Optionally replace local calculation with Home Assistant sensors by specifying electricity_cost, gas_cost, and total inside each period. Explicit entities take precedence and missing entities are not silently replaced by zero. No tariff or source sensor is written back.

## General table

```yaml
type: custom:ipad-table
title: Показания
headers: [Сейчас, Сегодня]
rows:
  - name: Электричество
    icon: mdi:flash
    icon_color: "#FBBF24"
    cells:
      - entity: sensor.kukhnia_gaz_meter_electricity_power
        decimals: 0
      - entity: sensor.kukhnia_gaz_meter_elektroenergiia_den
        unit: kWh
        unit_label: кВт·ч
        decimals: 0
appearance:
  show_resource_names: false
  horizontal_dividers: true
  vertical_dividers: true
  value_font_size: 30
  unit_font_size: 15
grid_options:
  columns: 12
  rows: auto
```

Up to four columns and twelve rows. Optional secondary_entity, secondary_unit, secondary_unit_label, secondary_decimals and secondary_color for a second line. Non-numeric states are shown as text if no target numeric unit is requested. Table is read-only.

## Graphs

```yaml
type: custom:ipad-graph
title: Мощность дома
hours_to_show: 24
entities:
  - entity: sensor.kukhnia_gaz_meter_electricity_power
    name: Мощность
    color: "#86EFAC"
show:
  extrema: true
  average: true
grid_options:
  columns: 24
  rows: auto
```

Native HA recorded history; multiple same-unit entities can be plotted. Window is 1–168 hours. While a visible graph's entity changes, a refresh is permitted at most every five minutes. This is not a long-term statistics/energy aggregation graph. Existing history-graph also works.

## Cameras

Create a separate camera view or place a camera card on the desired view:

```yaml
type: custom:ipad-camera
entity: camera.front_door
name: Вход
grid_options:
  columns: 12
  rows: auto
```

Replace camera.front_door with your actual HA camera entity. Existing native camera cell handles HLS/MJPEG, snapshot fallback and fullscreen, using the existing authenticated HA connection. No direct RTSP credentials or new exposed ports are required. Actual live video depends on camera integration, codec and network; use H.264 substream where available on older hardware. Start with one visible stream before adding more. Camera alias is native-only; standard picture-entity with a camera entity also uses the existing camera implementation.

## On-device acceptance checks

- Install over 355; confirm authorization, settings and alarm commands persist.
- Check dark table layout in landscape and portrait, real values, green costs, offline state and changes without reload.
- Check graph lines/period and refreshing; check camera live motion, fullscreen, back navigation and leaving camera view.
- Toggle kiosk off/on; wake-on-touch preference must be retained. This fixes a known destructive setting write; it does not prove the cause of the earlier power-loss incident.
- Monitor battery/temperature and stability with video; no claim of device testing from CI alone.
