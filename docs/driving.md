<p align="right"><a href="../README.md">← Back to README</a></p>

# Driving: chassis, handling, the bot driver, and the network

## Server-authoritative, and not predicted

The same decision gs-props and gs-npc make, and here it costs the most: it is the **driver's own input** going round trip, which is exactly what prediction exists to hide. It was considered properly and rejected anyway.

A vehicle is a rigid body with a contact solver under it. Iteration order, island membership and the last bits of every float differ between two machines, so two runs of the same drive diverge in a second or two. A predicted vehicle is therefore a corrected vehicle, and a correction on something a player is steering reads far worse than latency does: latency is a delay, and a correction is the vehicle moving somewhere the player did not put it.

**What is honest is smoothing.** A driver's client can interpolate the replicated transform toward where it is going, which hides the snapshot rate without inventing physics the server did not simulate. That is the game's to do in its renderer, and it is why `GSVehicleNetSync` marks the transform interpolated.

## Two measured facts about Godot's vehicle

Both confirmed against Godot's `scene/3d/physics/vehicle_body_3d.cpp` and by running it on 4.7.2:

- **A positive `engine_force` drives the body along +Z.** The source applies `rollingFriction = -m_engineForce * step` along `m_forwardWS = surfaceNormal.cross(axle)`, which on a level surface with the wheel's local +X as its axle is `Y × X = -Z`. The sign is inverted twice and the result is the opposite of `Node3D`'s forward, of `look_at`, and of every other convention in this family. **A car built the obvious way drives backwards while every number about it reads correctly**: `travelled > 1.0` passed and `forward_speed() > 0` did not.
- **A positive `steering` turns left.** `Basis(up, m_steering)` rotates about +Y.

`GSVehicleCommand` says forward is -Z and +1 steers right, because that is what the rest of this family says. `GSVehicleWheeled` does the translation once. The suite asserts **both directions**, not merely that the vehicle moved: a check that only measured "it turned" would pass for a car that turns the wrong way.

Two more from the same source, and both are why the forces are divided:

- `set_engine_force` writes the same figure onto **every traction wheel**, so a four-wheel-drive scene given the whole number accelerates twice as hard as a rear-wheel-drive one from the same tunables.
- `set_brake` writes onto **every wheel**, traction or not.

## Brakes are forces, and Godot wants an impulse

`brake_force` and `handbrake_force` are newtons at the road. Godot's wheel `brake` is not: `_update_friction` uses it as Bullet's `maxImpulse` for the rolling friction at the contact, in newton-seconds, once per physics step (the engine force on the line above is multiplied by the step; the brake is not). Handed newtons, a wheel could cancel more motion every step than the car had, so every vehicle stopped as hard as its tyres allowed whatever its tunables said: the default car from 50 km/h in 5.5 m, a loaded delivery truck in 0.7 m, and a car of twice the mass in exactly the same distance.

`GSVehicleWheeled` writes `force × step / wheels` onto every wheel, with the handbrake's share **added** on the rear wheels. The step is `step_seconds()`, the body's physics delta (so `Engine.time_scale` and a game ticking its vehicles at its own rate change nothing), never the delta `drive()` was handed. Measured on the suite's 800 kg jeep with the default 8100 N: 8.96 m from 50 km/h at 60 ticks, 8.83 m at 120, 16.35 m at twice the mass. Two more facts from the same function: **a wheel with any engine force ignores its brake** (throttle and brake together is throttle), and **with neither, a wheel has no rolling resistance at all**, so a coasting vehicle is slowed only by the body's damping.

That damping is `tunables.linear_damp`, written onto the body in `REPLACE` mode by `apply_body()`. 0.1 per second is Godot's project default, kept so no consumer's handling moved; it is a drag proportional to speed, which on a 4 t truck at 19 m/s was 8.5 kN and capped its speed. A chassis that models its own air and rolling resistance (delivery's `DdDrivetrain`) sets 0. A body that set its own damping on top of the project's (Godot's default COMBINE mode adds them) carries the sum in the tunables instead: mg-smash-copter's chopper is 0.22, its 0.12 plus the 0.1.

The raycast vehicle does not lock a wheel: a handbrake slows the rear and never breaks it loose into a slide (measured: a one-second handbrake turn at 15 m/s yaws less than the same turn without it, before and after this change). The slide is `tunables.handbrake_grip_fraction`: the handbrake wheels' `wheel_friction_slip` times that while it is held, back the tick it is released. 1.0 by default, so nothing tuned before moved. It is a threshold, not a slope: on mg-buses-from-hell's 2 t bus, from 12 m/s at full lock for a second, 1.0 turned 14 degrees and stopped dead, 0.25 and 0.2 still turned less than no handbrake (41), 0.15 stepped the back end out (71 degrees, 7 m/s left) and 0.1 spun it round. A sliding tyre also brakes worse: the same bus's straight-line handbrake stop went from 6.3 m to 16 m. Tune it per vehicle by driving it, and render it.

## One key to brake and reverse

`GSVehicleCommand.brake_then_reverse(forward_speed)` turns a negative throttle into the foot brake while the vehicle still rolls forward faster than `STOPPED_BELOW` (0.8 m/s), and into reverse once it has nearly stopped; a positive throttle while rolling backwards brakes the same way. That is how a driving game's S key works, and reverse thrust is not a substitute: it is `reverse_fraction` of the engine, a fraction of the brake, so a bus on S took 21 m from 15 m/s against the brake's 7.6.

**Opt-in, called by the game where it maps keys to a command, never by the chassis.** A bot's three-point turn asks for reverse while still rolling forward and means it; a chassis that rewrote every negative throttle would change every autopilot in the family. The speed is the vehicle's `forward_speed()` read where the command is applied, which is the server. mg-buses-from-hell and game-playlot call it; mg-dangerous-delivery does the same in its client sampler with its own threshold.

## Why Godot's raycast vehicle is used rather than replaced

`VehicleBody3D` is a raycast vehicle: a ray per wheel, a spring along it, a friction model at the contact point. Writing that again in GDScript would be the same algorithm, several hundred lines slower, on the main thread, and it is the part that is already correct.

What is **not** already there is the part `GSVehicleWheeled` is: wheel properties are exported per wheel in a scene, so a definition wanting a heavier version of the same car would need a second scene, and a server retuning grip would need a rebuild. Turning `GSVehicleTunables` into wheel properties at spawn is what makes handling *data*.

`GSVehicleHover` exists to prove that abstraction. A boat and a hovercraft are the same problem and neither can be a `VehicleBody3D`; if wheeled were the only chassis, "subclass `GSVehicleChassis`" would be an untested promise, which in this family is the same thing as a bug. `GSVehicleHover` deliberately does nothing with no ground under it (ground effect has nothing to push against). mg-smash-copter's helicopter is a game's own chassis named by `chassis_script_path`, which is the extension point working as meant: nothing here knows what a helicopter is.

## Handling numbers that are not obvious

| | |
| --- | --- |
| `steering_speed_falloff` | **The most important number in the file.** Full lock available at speed is a vehicle that spins on the first corner and a player who concludes the handling is broken. |
| `steering_rate_deg` | A rate, not an angle, which is what stops a keyboard being an on/off switch. Full lock on the tick a key goes down flips anything with a high centre of mass. |
| `centre_of_mass_drop` | The difference between a car and a thing that rolls over at every corner. A rigid body's default centre of mass is its origin, which on a vehicle scene is at or above the axle line. |
| `rear_grip_fraction` | Under 1.0 makes the back end let go first, deliberately. A player can drive out of oversteer and cannot drive out of understeer. |
| `reverse_fraction` | A vehicle that reverses as fast as it drives is one nobody turns round, and that reads as broken handling rather than as a choice. |
| `max_exit_speed` / `allow_exit_when_inverted` | See [handover.md](handover.md#the-hard-part-is-not-the-driving-it-is-the-handover). |

## The bot driver

`GSVehicleDriver` reads a position, a heading and a velocity and returns throttle, steer and brake. It knows nothing about physics and nothing about the world, deliberately three times over: it is testable with no physics server, it works for a chassis this addon has never seen, and it cannot quietly become a second place where driving is simulated.

**It does not path.** Give it a route (from gs-npc's graph, from a spline, from four points in a config file) and it follows it. Deciding where to go would make this addon depend on a navigation one.

- **The steering angle is computed in the vehicle's own basis**, not as a world yaw. A world yaw is the wrong question on anything that pitches or rolls, and a vehicle on a hillside pitches. `+1` steers right (`GSVehicleCommand`'s convention).
- **It brakes for corners rather than lifting off.** A driver that only lifts enters every corner at whatever speed the straight left it at, and understeers off the road.
- **It brakes on arrival rather than coasting.** A vehicle handed no command rolls on, and "arrived" then means "went past".
- **It notices being stuck and reverses out**, counter-steering while it reverses, because backing out along the line you drove in on puts you back where you were.

`waypoint_radius` defaults generously: a car cannot stop on a point, and a radius tighter than the turning circle produces a vehicle circling a waypoint it cannot quite touch.

**It is wired in.** `GSVehicleInstance.autopilot` is consulted by the spawner's tick for a vehicle with nobody in the driving seat; a driver nothing calls is a driver that does not exist. A person in the seat always wins: a passenger climbing into a convoy lorry takes it over rather than fighting the autopilot for the wheel.

The suite drives a **kinematic toy car** for the driver rather than a `VehicleBody3D`. What is tested is the decision (does it turn the right way, slow for the corner, notice it is stuck), and a real body answers that through a suspension model, a friction model and a solver, none of which is this addon's.

## In Rust when GameSpice Sim is loaded

`GSVehicleSpawner.tick` is one `GSSimVehicleFleet` call: it picks each stock wheeled and hover vehicle's command and drives it, and answers with the vehicles that are the script's (an autopilot aboard, a command class of a game's own, an override), which go through `GSVehicleBatch` as before. `gs_vehicle_pads.gd` looks at its pads in `GSSimVehiclePads`, a wreck's clock and smoke run in `GSSimVehicleWreckClock`; `GSVehicleBreakage` works out what its body felt and its damaged wheels' drag in `GSSimVehicleBreakage`. For driving, the GDScript is the spec and the override path: a chassis, tunables or vehicle script that overrides one of the steps keeps that vehicle on it, and so does calling `chassis.drive()` yourself (`GSVehicleBatch.native_drive = false` turns the library's off). Breakage's feel and drag, a wreck's clock and smoke and the sound loops have no script form: without gs-sim a vehicle feels no hits, a crash does not end and the loops are silent. The driver, a wreck's landing, debris and what a hit breaks are always script.

## Tracked, bike, boat, jet and helicopter

Five chassis push a `RigidBody3D` themselves, from `gs_vehicle_craft.gd`. A definition names one in `chassis_script_path`; `def.meta.chassis` sets any of its own numbers by name. Their scene is a `RigidBody3D` with a collision shape, which also places the wheels or hull points. Mass, engine force, brake force, top speed, reverse fraction and suspension travel come from the tunables.

| Chassis | Reads from the command | Its own numbers | Notes |
| --- | --- | --- | --- |
| `gs_vehicle_tracked.gd` | throttle, steer, brake | `road_wheels`, `turn_rate_deg`, `grip_along`, `grip_across` | Pivots on the spot; steers under the foot brake, not under the handbrake. `engine_force` must be over about 0.4 x weight |
| `gs_vehicle_bike.gd` | throttle, steer, brake, pitch, stunt | `grip`, `wheelie_deg`, `max_lean_deg`, `air_pitch_rate_deg` | Wheelie while `stunt` is held and the bike moves; pitch control in the air; gets up by itself |
| `gs_vehicle_boat.gd` | throttle, steer | `draft`, `side_damping`, `drag_along`, `rudder`, `heave_damping` | `water_height` is `func(x, z) -> float`, NAN where dry; `water_level` without it. Does not move on land |
| `gs_vehicle_jet.gd` | throttle, pitch, roll, yaw, boost, brake | `stall_speed`, `stall_angle_deg`, `corner_speed`, `boost_multiple`, `pitch_rate_deg`, `roll_rate_deg`, `yaw_rate_deg`, `nose_wheel_deg`, `zero_lift_drag`, `lever_rate` | The throttle moves a lever that stays put, and falls to idle with nobody in the seat. `engine_force` is dry thrust |
| `gs_vehicle_heli.gd` | throttle (collective), pitch and roll (cyclic), yaw (pedals) | `climb`, `sink`, `heave_damping`, `forward_drag`, `spool_up`, `spool_down`, `pitch_rate_deg`, `roll_rate_deg`, `yaw_rate_deg`, `max_tilt_deg`, `stability` | Collective 0 hovers. With nobody in the driving seat the engine stops and it falls. `engine_force` caps the rotor thrust (0: none). The collision shape places the skids |

`command.pitch`, `roll` and `yaw` are -1..1; `boost` and `stunt` are booleans. A hard landing or collision emits `impacted`, and the spawner takes it off the vehicle's health; a teleport does not count.

**One native call a tick.** A craft's gravity, command, steering, numbers, rays, solve, forces and crash check are one Rust call (`gs-sim-gdext/src/vehicle/craft_drive.rs`; the arithmetic is `gs-sim-vehicle/src/craft.rs`, and `gs_vehicle_physics.gd` keeps only the array layout). A subclass may override `_params`, `_rows`, `_solve`, `_ray_length`, `_water`, `wing_area`, `engine_force_for`, `_advance_steering` or `_drive`: Rust calls that hook and keeps the rest of the tick.

**Turrets** are `gs_vehicle_mounts.gd`, one per instance, read from `def.meta.mounts`: `set_aim`, `step`, `muzzle_transform`, `try_fire`, `ammo`, `reload`, and `specs` / `pull` / `apply` for replication. The game owns damage. A mount that does not sit about the hull's forward (a door gun) gives `yaw_center_deg` (positive is left); `yaw_limit_deg` is then the half width either side of it.

**A heavy four-wheeler** uses the wheeled chassis unchanged. Starting tunables for a 3 t utility truck (not yet judged in a game): `mass` 3000, `engine_force` 14000, `brake_force` 24000, `handbrake_force` 20000, `top_speed` 31, `steering_speed_falloff` 0.3, `suspension_travel` 0.35, `suspension_stiffness` 40, `damping_compression` 0.6, `damping_relaxation` 0.8, `friction_slip` 2.8, `centre_of_mass_drop` 0.7.

## Parts that come off

`GSVehicleDamage` is the model and has no nodes: parts (an id, a kind, a centre in the body's frame, a reach, a strength, a mass, the drawn node's path) and wheels (a tyre strength that bursts it, a hub strength that takes it off). A hit is a change of speed in m/s at a point, falling off linearly with distance over each part's reach, and anything under `min_share` of a part's strength is ignored, so a long scrape wears nothing while one hard swipe takes a mirror. A hit as a force or an impulse would need a strength table per vehicle mass; a change of speed does not.

`GSVehicleBreakage` is a child of the body. It sums the body's contact impulses each step (divided by the mass, that is the change of speed; `get_contact_local_position` is a world position in Godot 4 despite its name) and reads each wheel's landing from its point velocity into the contact normal on the step it touches down. A burst tyre keeps `popped_grip` of its grip, rolls on a smaller radius and thumps once a turn; a lost wheel's corner rides on its hub (half the radius), grips like steel, gives no traction, drags at `hub_drag` of its corner's load (which is the pull to that side) and emits `scraping` for the sparks. A part's mass comes off the body with it, which is how a load lost changes the drive. Measured in the suite: a rear-right wheel gone pulls a car right and costs it distance, and that corner sits lower than the other three.

Debris is cosmetic on every machine. Thrown pieces are copies of the drawn node (the original is hidden, so a repair only shows it again), live in a `GSVehicleDebris` with a budget, and collide only with what its `collision_mask` names, the road: a rigid body comes out differently on two machines, so a piece that could push a vehicle would split a server from its clients. The server decides losses; `to_dict()` carries them as ids and wheel states, and a client's breakage with `simulate = false` shows them through `apply_state` with the velocities the server sent. `GSVehicleDebris.carve` moves the triangles of a one-piece mesh inside a region onto a node of their own, so a model with no separate door can still lose one. It sorts the triangles in Rust when GameSpice Sim is loaded (`GSVehicleDebris.native_carve = false` keeps the script). It is a static call, so a game that cuts its own way calls its own function and hands the node to `throw()`.

## The client half and the crew

`client/` (camera from `def.meta.cameras`, HUD, audio, texture tier) and `crew/GSVehicleCrew` (bots that drive, board and man guns, with the host's nav and targets passed in; its thinking is GameSpice Sim's `GSSimVehicleMind`, whose pilots look along their path ten times a second and climb over or turn from what is there) are loaded by path by a host that wants them. A dedicated server loads none of `client/`, and nothing else in the addon depends on either. `meta.audio.rotor` is a helicopter's blade loop, turning up and running down as the drawn rotor does. The HUD draws `heading` as a compass tape, `collective` as a box and `warning` as a red line.

`crew/gs_vehicle_walker.gd` gets a bot to the vehicle: the host's route, asked for every few seconds, and the corner to walk at now. `runtime/gs_vehicle_run_over.gd` answers who a moving vehicle has just hit and for how much (speed times mass, once per cooldown); who is on foot, teams and the damage itself are the host's.

## Deliberately not here

- **No prediction.** A decision, not a gap.
- **No input.** A `GSVehicleCommand` is built by the game from a keyboard, a gamepad or a touch layout. GameSpice Player Controller's sampler is the model, and naming it here would make this addon fail to parse without it. The bot case is `GSVehicleDriver`.
- **No pathfinding for the driver.**
- **No damage model beyond a single health number.** Deformation, per-panel damage and wheels that come off are a game's; GameSpice Combat is where a weapon lives.
- **No fuel, no gearbox.** Each is a game's, and each would be a number in `meta` rather than a fork.
- **No towing, no trailers, no vehicles carrying vehicles.** A joint between two rigid bodies is a physics problem the seats layer has nothing to say about.
- **No 2D.** Everything here is `Vector3`.

## Animating the model

`client/gs_vehicle_animator.gd` poses a vehicle from how its body moves, so it works the same for a remote mirror. A definition asks for it with `meta.anim`; a headless server gets none.

`GSVehicleAudio.setup` attaches and feeds one, so a host with the audio needs nothing more; its `play("fire")` recoils only a one-gun vehicle, and a host with more calls `GSVehicleAudio.ammo(gun, rounds)` per gun. It also passes `GSVehicleAudio.crew(vehicle.occupants)` each frame for the doors. Never fed, a vehicle counts as occupied while it moves.

```gdscript
var animator := Animator.attach(vehicle_node, def)  # null without meta.anim
animator.feed(occupied)       # someone aboard (the side stand)
animator.ammo(&"cannon", n)   # a fall in rounds recoils that gun; fire(mount) does it directly
animator.crew(occupants)      # a seat that gains or loses its rider swings its door
```

| `meta.anim` key | Meaning |
|---|---|
| `wheelbase`, `half_track`, `max_steer_deg` | the steer angle worked out from the yaw rate |
| `parts` | `{path, ops: [["move"\|"turn", source, gain, axis]]}` |
| `rays` | `{path, radius, travel}`: suspension travel of each wheel |
| `tracks` | `{path, source, gain, axis}`: UV scroll |
| `flames` | `{path, radius, length}`: afterburner at a marker |
| `guns` | mount ids in `recoil0..3` order |
| `clips` | `{player, gear: [down, up], canopy: [open, close], stand: [down, up], doors: {seat_id: clip}}`; a door clip opens and shuts |
| `wake` | `{path, min_speed, width, height}`; foam on the water behind that node while the hull makes way (boats) |
| `gear_height`, `gear_speed` | the gear comes up above both |

Sources: `dist_l dist_r steer pitch roll yaw burn free_l free_r free_steer recoil0..recoil3 rotor sus0..`. The `free_` ones stay 0 while a `VehicleBody3D` simulates, which turns its own wheels. `rotor` is a rotor's turned angle in radians, spooling up while someone is aboard; use a larger gain for a tail rotor.

