class_name GSVehicleCommand
extends RefCounted

## What a driver is asking the vehicle to do this tick.
##
## [b]A command object rather than four arguments, for [code]GSFpsCommand[/code]'s
## reason[/b] — it is the thing a client sends, a demo records and a bot fabricates, and
## every one of those wants to build it without a controller present.
##
## [b]It is intent, not prediction.[/b] GameSpice Player Controller's command exists so a client
## can simulate the same movement the server will; this one exists so a client can tell
## the server what it wants. A vehicle is rigid-body simulated and therefore not
## reproducible across machines, so the client sends this and draws what comes back.
## See [GSVehicleSpawner] for the whole argument and for what was considered instead.

## -1 (full reverse) to 1 (full throttle).
var throttle: float = 0.0

## -1 (left) to 1 (right). The wheels turn toward this at the tunables' rate, so a
## keyboard sending 1 and an analogue stick sending 0.4 differ in the angle reached,
## not in how abruptly it arrives.
var steer: float = 0.0

## 0 to 1.
var brake: float = 0.0

var handbrake: bool = false

## Below this forward speed, in metres per second, [method brake_then_reverse] counts a
## vehicle as stopped and lets the reverse key reverse. A walking pace: low enough that
## nobody notices the moment the brake becomes reverse, high enough that a vehicle rocking
## on its springs at rest never needs a second press.
const STOPPED_BELOW := 0.8

## The rider wants out. Acted on once, on the tick it arrives.
var exit_requested: bool = false

## Where the rider is looking, as a yaw and pitch in radians, when the seat allows it.
var aim_yaw: float = 0.0
var aim_pitch: float = 0.0

## Flight and stunt controls, -1..1: nose up, roll right and yaw right are positive.
var pitch: float = 0.0
var roll: float = 0.0
var yaw: float = 0.0

## Afterburner, held.
var boost: bool = false

## Held to do the vehicle's trick (a motorcycle's wheelie).
var stunt: bool = false


static func make(
	p_throttle: float = 0.0, p_steer: float = 0.0, p_brake: float = 0.0
) -> GSVehicleCommand:
	var cmd := GSVehicleCommand.new()
	cmd.throttle = p_throttle
	cmd.steer = p_steer
	cmd.brake = p_brake
	return cmd


## One key for slowing down and for reversing, the way a driving game's keys work: a
## negative [member throttle] while still rolling forward faster than [param stopped_below]
## becomes the foot brake, and turns into reverse only once the vehicle has (nearly)
## stopped. The same the other way: throttle while rolling backwards brakes first. Returns
## itself so it chains after building the command.
##
## [b]Opt-in, called by the game that maps keys onto a command[/b], never by the chassis.
## A bot or a scripted manoeuvre that asks for reverse thrust while moving forward (a
## three-point turn settling between legs) means it, and a chassis that rewrote it would
## change every autopilot in the family. [param forward_speed] is
## [method GSVehicleInstance.forward_speed], read where the command is applied, which is
## the server for a vehicle.
##
## [b]Why the brake rather than reverse thrust:[/b] reverse is a fraction of the engine
## ([member GSVehicleTunables.reverse_fraction]) and the brake is usually several times
## that, so a vehicle on reverse thrust took two to three times as far to stop as the key
## list promised (a 2 t bus from 15 m/s: 21 m against 7.6 m).
func brake_then_reverse(forward_speed: float, stopped_below: float = STOPPED_BELOW) -> GSVehicleCommand:
	if throttle < 0.0 and forward_speed > stopped_below:
		brake = maxf(brake, -throttle)
		throttle = 0.0
	elif throttle > 0.0 and forward_speed < -stopped_below:
		brake = maxf(brake, throttle)
		throttle = 0.0

	return self


## Clamps everything into range. Called by the chassis before anything is applied.
##
## [b]On the server, on every command, whatever sent it.[/b] A client is a program the
## player can edit, and a throttle of 40 is 40 times the engine force with nothing
## erroring anywhere — the vehicle simply drives at an impossible speed and every other
## number stays plausible.
# hot-script: a few clamps on one object; crossing into Rust costs more than they do.
func sanitise() -> GSVehicleCommand:
	throttle = clampf(throttle, -1.0, 1.0)
	steer = clampf(steer, -1.0, 1.0)
	brake = clampf(brake, 0.0, 1.0)

	# NaN survives a clamp — `clampf(NAN, -1, 1)` is NAN — and one NaN reaching a
	# physics body puts its transform beyond recovery for the rest of the round, with
	# the vehicle vanishing rather than erroring. It costs three compares to refuse.
	if not is_finite(throttle):
		throttle = 0.0
	if not is_finite(steer):
		steer = 0.0
	if not is_finite(brake):
		brake = 0.0

	aim_yaw = 0.0 if not is_finite(aim_yaw) else fposmod(aim_yaw, TAU)
	aim_pitch = 0.0 if not is_finite(aim_pitch) else clampf(aim_pitch, -PI * 0.5, PI * 0.5)

	pitch = 0.0 if not is_finite(pitch) else clampf(pitch, -1.0, 1.0)
	roll = 0.0 if not is_finite(roll) else clampf(roll, -1.0, 1.0)
	yaw = 0.0 if not is_finite(yaw) else clampf(yaw, -1.0, 1.0)

	return self


## The command as it crosses the wire, in [method from_array]'s order. [member exit_requested] is bit 4 of the flags.
# hot-script: packs one command for the wire, once a tick per local driver.
func to_array() -> PackedFloat32Array:
	var flags := int(handbrake) | int(boost) << 1 | int(stunt) << 2 | int(exit_requested) << 3
	return PackedFloat32Array([throttle, steer, brake, aim_yaw, aim_pitch, pitch, roll, yaw, flags])  # perf-lint: allow alloc one small array per tick, for the wire


## A sanitised command from [method to_array]; an idle one for anything of the wrong size.
static func from_array(data: PackedFloat32Array) -> GSVehicleCommand:
	var cmd := GSVehicleCommand.new()

	if data.size() != 9:
		return cmd

	cmd.throttle = data[0]
	cmd.steer = data[1]
	cmd.brake = data[2]
	cmd.aim_yaw = data[3]
	cmd.aim_pitch = data[4]
	cmd.pitch = data[5]
	cmd.roll = data[6]
	cmd.yaw = data[7]
	var flags := 0 if not is_finite(data[8]) else int(data[8])
	cmd.handbrake = flags & 1 != 0
	cmd.boost = flags & 2 != 0
	cmd.stunt = flags & 4 != 0
	cmd.exit_requested = flags & 8 != 0
	return cmd.sanitise()


# hot-script: a few comparisons on one object; crossing into Rust costs more than they do.
func is_idle() -> bool:
	return (
		absf(throttle) < 0.001
		and absf(steer) < 0.001
		and brake < 0.001
		and not handbrake
		and absf(pitch) < 0.001
		and absf(roll) < 0.001
		and absf(yaw) < 0.001
		and not boost
		and not stunt
	)


func describe() -> Dictionary:
	return {
		"throttle": "%.2f" % throttle,
		"steer": "%.2f" % steer,
		"brake": "%.2f" % brake,
		"handbrake": handbrake,
		"pitch": "%.2f" % pitch,
		"roll": "%.2f" % roll,
		"yaw": "%.2f" % yaw,
		"boost": boost,
		"stunt": stunt,
	}
