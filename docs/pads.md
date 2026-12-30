<p align="right"><a href="../README.md">← Back to README</a></p>

# Vehicle spawn pads

`addons/gs_vehicle/runtime/gs_vehicle_pads.gd` keeps a map's pads filled. A map's pads are `<world>.pads.json` beside its world document (or `vehicle_pads` in the world document), read by `read_world()` and written by GameSpice Game's map editor (Vehicles tab).

```json
{
	"format": "gs-vehicle-pads",
	"version": 1,
	"vehicle_pads": [
		{"id": "pad-1", "vehicle": "jeep", "pos": [12, 0, -40], "yaw": 90,
		 "team": "1", "respawn_sec": 30, "abandon_sec": 60, "enabled": true},
		{"id": "pad-2", "vehicle": "random", "category": "land", "pos": [30, 0, 8], "yaw": 0,
		 "min_players": 8, "max_players": 0}
	]
}
```

| Field | Default | What |
| --- | --- | --- |
| `id` | required | Unique in the file |
| `vehicle` | required | A catalogue id, or `random` |
| `pos` | required | `[x, y, z]`, the ground under the vehicle |
| `yaw` | 0 | Degrees |
| `team` | `""` | Only this team gets in; `""` is anyone |
| `respawn_sec` | 30 | After the last one is gone |
| `abandon_sec` | 60 | An empty one away from the pad is taken back; 0 never |
| `enabled` | true | |
| `min_players` | 0 | The pad is on from this many players |
| `max_players` | 0 | and up to this many; 0 is no limit |
| `category` | `""` | For `random`: `""` (land, a boat on water), `land`, `water`, `air`, `any` |

A file from before the last three fields reads as it did.

## Random

The type is picked from the spawner's enabled, installed catalogue when the pad is put in force (map load or an edit of that pad) and kept for its respawns. A new provider's vehicles join the choice by themselves. Where a type works comes from its definition: category `water`/`boat` or `meta.water_only` is water only; `air`/`plane`/`jet`/`helicopter`/`heli` or `meta.flies` is air, picked only by a `category` of `air` or `any`; anything else is land. Water needs `water_fn`. `pads()` gives the picked id as `vehicle`, with `random: true`.

## Player count

The host sets `players_fn`; who counts (bots or not) is its setting. The first look with somebody in decides at once; after that the count has to stay across a limit for 10 s (`HOLD_SEC`). A pad that goes off takes its empty vehicle: at once on the pad, after `abandon_sec` elsewhere. A vehicle somebody is in is never taken: if its pad is edited or deleted meanwhile it stays in the world as a stray (`strays()`, ids starting `stray:`) until it is left, so a host that shows pads to clients sends `pads()` and `strays()`.

## Removing a map's own pads

Saving writes the whole list, and an empty list counts: it stays empty. An exported game cannot write `res://`, so the editor's copy goes to `user://world_edits/<world>/` and is read first.

## Checking pads files

```
tools/check_pads.py <dir or file>... [--catalogue <catalogue.json>]...
```

Exits non-zero on a wrong format, a field of the wrong type, a repeated id, `max_players` below `min_players`, an unknown field, or (with catalogues) a vehicle no catalogue has.
