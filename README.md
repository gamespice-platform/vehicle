[![Vehicle - GameSpice addon](https://raw.githubusercontent.com/gamespice-platform/vehicle/main/docs/banner.png)](https://moddingcommunity.com/a/30-gs-vehicle)

Vehicles for Godot 4.7+: a catalogue of definitions, handling as layered configuration, seats as data, and a safe handover when a player gets in or out. Add it when players should be able to drive somewhere rather than only walk.

GameSpice addon, MIT licensed, built with Claude Code. `examples/vehicle_selftest.tscn` is the headless test. Several games in [Zee's Games](https://zeesgames.com) put players in vehicles with it, on live servers built from GameSpice addons. Bug reports go to the [issue tracker](https://github.com/gamespice-platform/vehicle/issues).

## In game

The vehicles [Fatal Contact](https://github.com/zees-games/game-fatal-contact) defines for this addon. These are model renders, not match footage; in FC they are off by default and not published yet.

| Tank | Utility truck | Strike jet |
| --- | --- | --- |
| ![Tank](https://raw.githubusercontent.com/zees-games/fc-vehicles/main/docs/img/tank.webp) | ![Utility truck](https://raw.githubusercontent.com/zees-games/fc-vehicles/main/docs/img/humvee.webp) | ![Strike jet](https://raw.githubusercontent.com/zees-games/fc-vehicles/main/docs/img/jet.webp) |

## What it does

| Feature | State |
| --- | --- |
| Catalogue of vehicle definitions, handling as layered configuration | Works |
| Seats as data | Works |
| Safe handover on entry and exit, even upside down or at speed | Works |
| Server-authoritative driving | Works |
| Chassis kinds: `WHEELED` (`VehicleBody3D`), `HOVER` (raycast suspension), `CUSTOM`, or your own `GSVehicleChassis` | Works |
| Autopilot along a route for bots and delivery vehicles (`GSVehicleDriver`) | Works |
| Route planning | Not here: routes come from GameSpice NPC, a spline or a config file |

## Install / Getting started

1. Get [Godot 4.7+](https://godotengine.org/download).
2. Either use [GameSpice Bootstrap](https://github.com/gamespice-platform/bootstrap), which clones every project and links the addons, or copy `addons/gs_vehicle/` and [GameSpice Core](https://github.com/gamespice-platform/core)'s `addons/gs_core/` into your project and enable gs-vehicle in *Project > Project Settings > Plugins*.

GameSpice Core is the only dependency.

```bash
git clone https://github.com/gamespice-platform/vehicle
cp -r vehicle/addons/gs_vehicle your-project/addons/   # then enable the plugin; copy gs_core too
```

## Use

```gdscript
var vehicles := GSVehicleSpawner.new()
vehicles.authoritative = true                  # on the server only
vehicles.catalogue = catalogue
vehicles.world_ref = GSNodeRef.of_path(^"../World")

# Where the game stops the player's own controller and moves their camera.
vehicles.ride.on_seated = _player_got_in
vehicles.ride.on_unseated = _player_got_out

add_child(vehicles)

var jeep := vehicles.spawn(&"jeep", at, &"alice")
vehicles.ride.enter(jeep, &"alice", alice_node)

# Every simulated tick:
vehicles.set_command(jeep.instance_id, &"alice", command)
vehicles.tick(delta)
```

A definition:

```gdscript
var jeep := GSVehicleDef.make(&"jeep", "res://vehicles/jeep.tscn")

var driver := GSVehicleSeat.make(&"driver", true)
driver.seat_offset = Vector3(-0.4, 0.9, -0.4)

var gunner := GSVehicleSeat.make(&"gunner")
gunner.may_fire = true
gunner.attach_path = ^"Turret"

jeep.seats = [driver, gunner]
jeep.tunables = handling          # a GSConfig: retunable in a file
catalogue.add(jeep)
```

## Getting out safely

A player in a vehicle is a player whose controller must stop simulating, whose camera belongs to the vehicle, and who has to be put back somewhere legal on exit, even if the vehicle is upside down or moving fast. A seat carries candidate exit positions in preference order. `GSVehicleRide` sweeps a body-sized capsule at each, and refuses the exit when none is free.

## Server-authoritative

Rigid-body physics is not identical on two machines, so the server simulates vehicles and clients draw what it sends. A driver's client interpolates the replicated transform instead of predicting it.

## Chassis kinds

| Kind | What it is |
| --- | --- |
| `WHEELED` | Godot's `VehicleBody3D` with the tunables written onto its wheels. |
| `HOVER` | Raycast suspension on a plain `RigidBody3D`: hovercraft, skiff, barge. |
| `CUSTOM` | Your game drives it; GameSpice Vehicle keeps the seats and bookkeeping. |
| Your own | A `GSVehicleChassis` subclass, named by path so a GameSpice Cloud pack can deliver it. |

Godot's `VehicleBody3D` drives along +Z for a positive `engine_force` and turns left for a positive `steering`. `GSVehicleCommand` uses the family's usual conventions and `GSVehicleWheeled` does the translation, so games never have to.

## Driving without a person

`GSVehicleDriver` produces commands from a route, for bots or delivery vehicles.

```gdscript
var driver := GSVehicleDriver.new()
driver.target_speed = 16.0
driver.set_route(PackedVector3Array([checkpoint_a, checkpoint_b, depot]))

jeep.autopilot = driver          # the spawner's tick drives it from here
```

It steers in the vehicle's own frame, brakes for corners, slows towards the last waypoint, and reverses out when stuck. It does not plan routes; they come from GameSpice NPC's graph, a spline or a config file. A person in the driving seat always wins.

## Testing

Import the project once, then run `examples/vehicle_selftest.tscn` headless with Godot. It exits non-zero on failure.

## Documentation

- [`docs/driving.md`](docs/driving.md): Driving: chassis, handling, the bot driver, and the network.
- [`docs/handover.md`](docs/handover.md): The handover, the spawner, and a vehicle's lifetime.
- [`docs/history.md`](docs/history.md): History.
- [`docs/pads.md`](docs/pads.md): addons/gs_vehicle/runtime/gs_vehicle_pads.gd keeps a map's pads filled.

## Used by

### Zee's Games

Zee's Games is a collection of games I made on GameSpice, for demonstration and for fun. They show what the platform can do, and they run on live servers you can join. Anybody can create games on GameSpice, and each addon is its own repository and can be used separately from the games and from the rest of GameSpice.

These games vendor this addon:

- [Playlot](https://zeesgames.com/playlot) - spawnable vehicles with seats and network sync
- [Buses From Hell](https://zeesgames.com/buses-from-hell) - the buses, with seats, commands and network sync
- [Smash Copter](https://zeesgames.com/smash-copter) - the copter, with its seat and network sync
- [Wipeout](https://zeesgames.com/wipeout) - network sync for the props on the course
- [Dangerous Delivery](https://zeesgames.com/dangerous-delivery) - the trucks: driver, commands, damage and debris

The whole collection is at [zeesgames.com](https://zeesgames.com).

## Status

GameSpice is still a big work in progress and in active development. A lot of it works, but it is not ready yet.

GameSpice and the games built on it are now over 1.5 million lines of code as a whole. There is a lot to it, and that is a big part of why things take time. It is developed by one person right now, [gamemann](https://github.com/gamemann).

Expect rough edges and breaking changes. No dates are promised. Report problems on the [issue tracker](https://github.com/gamespice-platform/vehicle/issues).

## Licence

MIT licence, see [LICENSE](LICENSE). The only closed part of the [**GameSpice**](https://gamespice.net) platform is the web back end; you can use your own instead of GameSpice's.
