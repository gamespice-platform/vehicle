extends RefCounted

## The layout of the flat arrays the tracked, bike, boat, jet and helicopter chassis hand to GameSpice Sim's
## [code]GSSimVehicleCraft[/code], whose Rust holds the arithmetic.
##
## Input: a header (body), the command, [constant PARAMS] onwards the chassis' 16 numbers, [constant ROWS] onwards one
## row of [constant ROW] per wheel or hull point. Output: 4 numbers of state, a torque, then (force, arm) sixes.

const RIGHT := 0
const UP := 3
const BACK := 6
const ORIGIN := 9
const LINEAR := 12
const ANGULAR := 15
const MASS := 18
const DT := 19
const INERTIA := 20
const GRAVITY := 23
const COM := 24
const THROTTLE := 27
const STEER := 28
const BRAKE := 29
const HANDBRAKE := 30
const PITCH := 31
const ROLL := 32
const YAW := 33
const BOOST := 34
const STUNT := 35
const PARAMS := 36
const ROWS := 52
## x, y, z (world), hit or wet, distance or water height, normal, side.
const ROW := 9
const HEAD := 7
const MOUNT_ROW := 11
